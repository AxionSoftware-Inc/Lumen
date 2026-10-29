import 'package:flutter/material.dart';

import '../../core/application/render_scene/render_scene_models.dart';
import 'architectural_edge_extractor.dart';
import 'architectural_render_mode.dart';
import 'architectural_shader_engine.dart';
import 'architectural_style_controller.dart';

/// Adapter bridging Arvela's [RenderScene] objects with the architectural style pipeline.
class ArchitecturalStyleAdapter {
  const ArchitecturalStyleAdapter({
    this.shaderEngine = const ArchitecturalShaderEngine(),
    this.edgeExtractor = const ArchitecturalEdgeExtractor(),
  });

  final ArchitecturalShaderEngine shaderEngine;
  final ArchitecturalEdgeExtractor edgeExtractor;

  /// Enhances or replaces a triangle's color based on the active architectural style.
  ///
  /// Can be hooked into any custom painter with a single line:
  /// ```dart
  /// color = styleAdapter.shadeTriangleColor(
  ///   baseColor: originalColor,
  ///   points: trianglePoints,
  ///   options: controller.options,
  /// );
  /// ```
  Color shadeTriangleColor({
    required Color baseColor,
    required List<RenderScenePoint> points,
    required ArchitecturalStyleOptions options,
  }) {
    if (points.length < 3) return baseColor;

    final p0 = points[0];
    final p1 = points[1];
    final p2 = points[2];

    final v0 = StyleVector3D(p0.x, p0.y, p0.z);
    final v1 = StyleVector3D(p1.x, p1.y, p1.z);
    final v2 = StyleVector3D(p2.x, p2.y, p2.z);

    final normal = (v1 - v0).cross(v2 - v0).normalized();

    // Check downward bias for cavity/soffit shadowing
    final cavityWeight = normal.z < -0.1 ? 0.7 : 0.0;

    return shaderEngine.shadeFace(
      normal: normal,
      originalColor: baseColor,
      options: options,
      cavityOcclusion: cavityWeight,
    );
  }

  /// Extracts 3D feature edges from an Arvela [RenderSceneMesh].
  List<StylizedEdge3D> extractMeshEdges({
    required RenderSceneMesh mesh,
    required ArchitecturalStyleOptions options,
  }) {
    if (!mesh.hasGeometry) return const <StylizedEdge3D>[];

    final vertices = mesh.positions
        .map((p) => StyleVector3D(p.x, p.y, p.z))
        .toList(growable: false);

    return edgeExtractor.extractFromVertices(
      cacheKey: mesh,
      vertices: vertices,
      indices: mesh.indices,
      creaseAngleDegrees: options.creaseAngleDegrees,
    );
  }
}

/// Standalone Flutter widget that overlays the floating style toolbar onto any viewport.
class ArchitecturalStyleViewportWrapper extends StatelessWidget {
  const ArchitecturalStyleViewportWrapper({
    super.key,
    required this.controller,
    required this.child,
    this.toolbarAlignment = Alignment.topRight,
  });

  final ArchitecturalStyleController controller;
  final Widget child;
  final Alignment toolbarAlignment;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(child: child),
        Positioned.fill(
          child: IgnorePointer(
            ignoring: false,
            child: Align(
              alignment: toolbarAlignment,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12.0),
                  child: ListenableBuilder(
                    listenable: controller,
                    builder: (context, _) {
                      return const SizedBox.shrink();
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
