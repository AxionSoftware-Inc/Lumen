import 'package:flutter/material.dart';

import 'architectural_edge_extractor.dart';
import 'architectural_render_mode.dart';
import 'architectural_shader_engine.dart';

/// 2D projected triangle with 3D normal metadata ready for stylized rasterization.
@immutable
class StylizedProjectedTriangle {
  const StylizedProjectedTriangle({
    required this.a,
    required this.b,
    required this.c,
    required this.depth,
    required this.normal,
    required this.originalColor,
    this.cavityOcclusion = 0.0,
  });

  final Offset a;
  final Offset b;
  final Offset c;
  final double depth;
  final StyleVector3D normal;
  final Color originalColor;
  final double cavityOcclusion;

  double get area =>
      ((b.dx - a.dx) * (c.dy - a.dy) - (c.dx - a.dx) * (b.dy - a.dy)).abs() *
      0.5;
}

/// 2D projected feature edge ready for crisp vector line rasterization.
@immutable
class StylizedProjectedEdge {
  const StylizedProjectedEdge({
    required this.start,
    required this.end,
    required this.depth,
    required this.isBoundary,
    required this.dihedralAngleDegrees,
  });

  final Offset start;
  final Offset end;
  final double depth;
  final bool isBoundary;
  final double dihedralAngleDegrees;
}

/// High-performance architectural style painter.
///
/// Draws stylized faces, ambient cavity shadows, and sharp architectural edges.
class ArchitecturalStylePainter extends CustomPainter {
  ArchitecturalStylePainter({
    required this.triangles,
    this.edges = const <StylizedProjectedEdge>[],
    required this.options,
    this.shaderEngine = const ArchitecturalShaderEngine(),
  });

  final List<StylizedProjectedTriangle> triangles;
  final List<StylizedProjectedEdge> edges;
  final ArchitecturalStyleOptions options;
  final ArchitecturalShaderEngine shaderEngine;

  @override
  void paint(Canvas canvas, Size size) {
    if (triangles.isEmpty && edges.isEmpty) return;

    // 1. Sort triangles back-to-front (Painter's algorithm)
    final sortedTriangles = List<StylizedProjectedTriangle>.of(triangles)
      ..sort((t1, t2) => t2.depth.compareTo(t1.depth));

    final facePath = Path();
    final fillPaint = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    // 2. Render stylized faces
    for (final tri in sortedTriangles) {
      if (tri.area < 0.2) continue;

      final color = shaderEngine.shadeFace(
        normal: tri.normal,
        originalColor: tri.originalColor,
        options: options,
        cavityOcclusion: tri.cavityOcclusion,
      );

      fillPaint.color = color;
      facePath.reset();
      facePath.moveTo(tri.a.dx, tri.a.dy);
      facePath.lineTo(tri.b.dx, tri.b.dy);
      facePath.lineTo(tri.c.dx, tri.c.dy);
      facePath.close();

      canvas.drawPath(facePath, fillPaint);
    }

    // 3. Render crisp architectural edges on top
    if (options.showEdges && edges.isNotEmpty) {
      final edgePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true;

      // Group edges to minimize state changes
      for (final edge in edges) {
        final stroke = shaderEngine.resolveEdgeStroke(
          edge: StylizedEdge3D(
            start: StyleVector3D(edge.start.dx, edge.start.dy, edge.depth),
            end: StyleVector3D(edge.end.dx, edge.end.dy, edge.depth),
            isBoundary: edge.isBoundary,
            dihedralAngleDegrees: edge.dihedralAngleDegrees,
          ),
          options: options,
        );

        edgePaint.color = stroke.color;
        edgePaint.strokeWidth = stroke.width;

        canvas.drawLine(edge.start, edge.end, edgePaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant ArchitecturalStylePainter oldDelegate) {
    return oldDelegate.options != options ||
        oldDelegate.triangles.length != triangles.length ||
        oldDelegate.edges.length != edges.length;
  }
}
