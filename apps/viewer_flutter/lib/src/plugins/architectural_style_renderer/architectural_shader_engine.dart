import 'dart:math' as math;
import 'package:flutter/material.dart';

import 'architectural_edge_extractor.dart';
import 'architectural_render_mode.dart';


/// Shading and lighting calculation engine for architectural modes.
///
/// Designed to run in real-time on tablet CPU/GPU without allocating heavy objects.
class ArchitecturalShaderEngine {
  const ArchitecturalShaderEngine();

  /// Computes the stylized surface color for a triangle face based on the active options.
  Color shadeFace({
    required StyleVector3D normal,
    required Color originalColor,
    required ArchitecturalStyleOptions options,
    double cavityOcclusion = 0.0,
    bool inShadow = false,
  }) {
    final lightVecRaw = options.normalizedLightVector;
    final lightDir = StyleVector3D(lightVecRaw[0], lightVecRaw[1], lightVecRaw[2]);

    final norm = normal.normalized();
    final dotVal = norm.dot(lightDir);

    // Direct sun diffuse: 0 when in shadow or facing away from the sun
    final isBackfacingLight = dotVal <= 0.001;
    final isShaded = inShadow || isBackfacingLight;

    // Diffuse falloff for sunlit surfaces
    final diffuse = isShaded ? 0.0 : math.max(0.0, dotVal);

    // Sky / ground hemisphere gradient (architectural skylight)
    final skyFactor = ((norm.z + 1.0) * 0.5).clamp(0.0, 1.0);

    // Cavity / crevice darkening factor
    final aoFactor = (1.0 - (cavityOcclusion * options.ambientOcclusionIntensity))
        .clamp(0.2, 1.0);

    return switch (options.mode) {
      ArchitecturalRenderMode.clay => _shadeClay(
          baseColor: options.clayTone.baseSurfaceColor,
          diffuse: diffuse,
          skyFactor: skyFactor,
          aoFactor: aoFactor,
          alpha: options.surfaceAlpha,
          options: options,
          inShadow: isShaded,
        ),
      ArchitecturalRenderMode.hiddenLine => _shadeHiddenLine(
          paperColor: options.paperColor,
          diffuse: diffuse,
          alpha: options.surfaceAlpha,
          isCyan: options.clayTone == ClayTone.blueprintCyan,
          inShadow: isShaded,
        ),
      ArchitecturalRenderMode.shadedWithEdges => _shadeShaded(
          originalColor: originalColor,
          diffuse: diffuse,
          skyFactor: skyFactor,
          aoFactor: aoFactor,
          alpha: options.surfaceAlpha,
          options: options,
          inShadow: isShaded,
        ),
    };
  }

  /// Clay / Plaster mode shading: smooth gradient from plaster highlight to soft shadow.
  Color _shadeClay({
    required Color baseColor,
    required double diffuse,
    required double skyFactor,
    required double aoFactor,
    required double alpha,
    required ArchitecturalStyleOptions options,
    bool inShadow = false,
  }) {
    final amb = options.ambientLightIntensity;
    final dir = options.directionalLightIntensity;

    final sunLight = inShadow ? 0.0 : (dir * diffuse);
    final ambientLight = amb * (0.75 + 0.25 * skyFactor);

    final light = (ambientLight + sunLight) * aoFactor;
    final clampedLight = inShadow
        ? (light * 0.95).clamp(0.32, 0.55)
        : light.clamp(0.50, 1.10);

    final r = (baseColor.r * clampedLight * 255.0).round().clamp(0, 255);
    final g = (baseColor.g * clampedLight * 255.0).round().clamp(0, 255);
    final b = (baseColor.b * clampedLight * 255.0).round().clamp(0, 255);

    return Color.fromARGB(
      (alpha * 255.0).round().clamp(0, 255),
      r,
      g,
      b,
    );
  }

  /// Hidden Line / Blueprint mode shading: pristine uniform surfaces.
  Color _shadeHiddenLine({
    required Color paperColor,
    required double diffuse,
    required double alpha,
    required bool isCyan,
    bool inShadow = false,
  }) {
    if (isCyan) {
      final shade = inShadow ? 0.72 : (0.85 + (diffuse * 0.15));
      return Color.fromARGB(
        (alpha * 255.0).round().clamp(0, 255),
        (0x1E * shade).round().clamp(0, 255),
        (0x3A * shade).round().clamp(0, 255),
        (0x8A * shade).round().clamp(0, 255),
      );
    }

    // Clean drafting paper: shadowed faces receive a subtle architectural tint
    final subtleTonalLift = inShadow ? 0.96 : (0.98 + (diffuse * 0.02));
    final r = (paperColor.r * subtleTonalLift * 255.0).round().clamp(0, 255);
    final g = (paperColor.g * subtleTonalLift * 255.0).round().clamp(0, 255);
    final b = (paperColor.b * subtleTonalLift * 255.0).round().clamp(0, 255);

    return Color.fromARGB(
      (alpha * 255.0).round().clamp(0, 255),
      r,
      g,
      b,
    );
  }

  /// Shaded with Edges mode: preserves original material colors with rich volume.
  Color _shadeShaded({
    required Color originalColor,
    required double diffuse,
    required double skyFactor,
    required double aoFactor,
    required double alpha,
    required ArchitecturalStyleOptions options,
    bool inShadow = false,
  }) {
    final amb = options.ambientLightIntensity;
    final dir = options.directionalLightIntensity;

    final sunLight = inShadow ? 0.0 : (dir * diffuse);
    final ambientLight = amb * (0.72 + 0.28 * skyFactor);

    final light = (ambientLight + sunLight) * aoFactor;
    final clampedLight = inShadow
        ? (light * 0.95).clamp(0.32, 0.52)
        : light.clamp(0.48, 1.08);

    final origR = originalColor.r;
    final origG = originalColor.g;
    final origB = originalColor.b;

    return Color.fromARGB(
      (originalColor.a * alpha * 255.0).round().clamp(0, 255),
      (origR * clampedLight * 255.0).round().clamp(0, 255),
      (origG * clampedLight * 255.0).round().clamp(0, 255),
      (origB * clampedLight * 255.0).round().clamp(0, 255),
    );
  }

  /// Resolves the stroke properties for a feature edge.
  ({Color color, double width}) resolveEdgeStroke({
    required StylizedEdge3D edge,
    required ArchitecturalStyleOptions options,
  }) {
    final baseColor = options.resolvedEdgeColor;
    final baseWidth = options.edgeWidth;

    if (edge.isBoundary) {
      // Silhouette / outer edge is slightly more prominent for architectural clarity
      return (
        color: baseColor,
        width: baseWidth * 1.35,
      );
    }

    // Crease edge scale based on dihedral angle sharpness
    final sharpness = (edge.dihedralAngleDegrees / 90.0).clamp(0.7, 1.2);
    return (
      color: baseColor.withValues(alpha: 0.88),
      width: (baseWidth * sharpness).clamp(0.75, 3.0),
    );
  }
}
