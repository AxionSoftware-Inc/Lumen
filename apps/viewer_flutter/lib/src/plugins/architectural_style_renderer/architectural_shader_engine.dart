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
  }) {
    final lightVecRaw = options.normalizedLightVector;
    final lightDir = StyleVector3D(lightVecRaw[0], lightVecRaw[1], lightVecRaw[2]);

    final norm = normal.normalized();
    final dotVal = norm.dot(lightDir);

    // Half-Lambert wrap diffuse for soft architectural studio lighting
    final diffuseWrap = ((dotVal + 1.0) * 0.5).clamp(0.0, 1.0);

    // Sky / ground hemisphere gradient (architectural skylight)
    final skyFactor = ((norm.z + 1.0) * 0.5).clamp(0.0, 1.0);

    // Cavity / crevice darkening factor
    final aoFactor = (1.0 - (cavityOcclusion * options.ambientOcclusionIntensity))
        .clamp(0.2, 1.0);

    return switch (options.mode) {
      ArchitecturalRenderMode.clay => _shadeClay(
          baseColor: options.clayTone.baseSurfaceColor,
          diffuse: diffuseWrap,
          skyFactor: skyFactor,
          aoFactor: aoFactor,
          alpha: options.surfaceAlpha,
          options: options,
        ),
      ArchitecturalRenderMode.hiddenLine => _shadeHiddenLine(
          paperColor: options.paperColor,
          diffuse: diffuseWrap,
          alpha: options.surfaceAlpha,
          isCyan: options.clayTone == ClayTone.blueprintCyan,
        ),
      ArchitecturalRenderMode.shadedWithEdges => _shadeShaded(
          originalColor: originalColor,
          diffuse: diffuseWrap,
          skyFactor: skyFactor,
          aoFactor: aoFactor,
          alpha: options.surfaceAlpha,
          options: options,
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
  }) {
    final amb = options.ambientLightIntensity;
    final dir = options.directionalLightIntensity;

    // Combined lighting coefficient
    final light = (amb * (0.8 + 0.2 * skyFactor) + dir * diffuse) * aoFactor;
    final clampedLight = light.clamp(0.40, 1.08);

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
  }) {
    if (isCyan) {
      // Blueprint cyan tint
      final shade = 0.85 + (diffuse * 0.15);
      return Color.fromARGB(
        (alpha * 255.0).round().clamp(0, 255),
        (0x1E * shade).round().clamp(0, 255),
        (0x3A * shade).round().clamp(0, 255),
        (0x8A * shade).round().clamp(0, 255),
      );
    }

    // Clean drafting paper with subtle depth (0.97 - 1.0) to prevent total flatness
    final subtleTonalLift = 0.96 + (diffuse * 0.04);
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
  }) {
    final amb = options.ambientLightIntensity;
    final dir = options.directionalLightIntensity;

    final light = (amb * (0.85 + 0.15 * skyFactor) + dir * diffuse) * aoFactor;
    final clampedLight = light.clamp(0.45, 1.05);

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
