import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

import '../../core/application/render_scene/render_scene_models.dart';
import '../../features/viewer/presentation/viewport/render_scene_viewport_projection.dart';
import '../../features/viewer/presentation/viewport/render_scene_viewport_types.dart';
import 'architectural_edge_extractor.dart';
import 'architectural_render_mode.dart';
import 'architectural_shader_engine.dart';

class _RenderedTriangle {
  const _RenderedTriangle({
    required this.a,
    required this.b,
    required this.c,
    required this.depth,
    required this.fillColor,
  });

  final Offset a;
  final Offset b;
  final Offset c;
  final double depth;
  final Color fillColor;
}

/// Standalone, high-fidelity architectural vector/drawing renderer.
///
/// Produces crisp CAD drawings, blueprint schematics, and clay presentation
/// renders offscreen at full resolution (e.g. 1920x1080) for display and export.
class ArchitecturalDrawingRenderer {
  const ArchitecturalDrawingRenderer({
    this.shaderEngine = const ArchitecturalShaderEngine(),
    this.edgeExtractor = const ArchitecturalEdgeExtractor(),
  });

  final ArchitecturalShaderEngine shaderEngine;
  final ArchitecturalEdgeExtractor edgeExtractor;

  /// Renders the 3D scene from the given camera perspective into PNG image bytes.
  Future<Uint8List> renderToPngBytes({
    required RenderScene scene,
    required RenderSceneCameraState camera,
    required ArchitecturalStyleOptions options,
    Size targetSize = const Size(1920, 1080),
    RenderSceneOrbitProjectionStyle orbitProjectionStyle =
        RenderSceneOrbitProjectionStyle.perspective,
    String? projectName,
    String? cameraLabel,
    Set<String>? visibleKinds,
  }) async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);

    paintDrawing(
      canvas: canvas,
      targetSize: targetSize,
      scene: scene,
      camera: camera,
      options: options,
      orbitProjectionStyle: orbitProjectionStyle,
      projectName: projectName,
      cameraLabel: cameraLabel,
      visibleKinds: visibleKinds,
    );

    final picture = recorder.endRecording();
    final image = await picture.toImage(
      targetSize.width.round(),
      targetSize.height.round(),
    );

    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        throw StateError('Failed to encode rendered image into PNG format.');
      }
      return byteData.buffer.asUint8List();
    } finally {
      image.dispose();
      picture.dispose();
    }
  }

  /// Direct canvas painting method for drawing renderer.
  void paintDrawing({
    required Canvas canvas,
    required Size targetSize,
    required RenderScene scene,
    required RenderSceneCameraState camera,
    required ArchitecturalStyleOptions options,
    RenderSceneOrbitProjectionStyle orbitProjectionStyle =
        RenderSceneOrbitProjectionStyle.perspective,
    String? projectName,
    String? cameraLabel,
    Set<String>? visibleKinds,
  }) {
    final width = targetSize.width;
    final height = targetSize.height;

    final isBlueprint = options.clayTone == ClayTone.blueprintCyan ||
        (options.mode == ArchitecturalRenderMode.hiddenLine &&
            options.clayTone == ClayTone.blueprintCyan);

    // 1. Draw Canvas Background
    final bgColor = isBlueprint
        ? const Color(0xFF0C2146)
        : options.resolvedBackgroundColor;

    canvas.drawRect(
      Offset.zero & targetSize,
      Paint()
        ..color = bgColor
        ..style = PaintingStyle.fill,
    );

    // 2. Blueprint or Technical drafting grid
    if (isBlueprint) {
      _drawBlueprintGrid(canvas, targetSize);
    } else if (options.mode == ArchitecturalRenderMode.hiddenLine) {
      _drawSubtlePaperBorder(canvas, targetSize);
    }

    // 3. Build 3D Projection
    final projection = RenderSceneProjection(
      sceneBounds: scene.bounds,
      canvasSize: targetSize,
      projectionMode: RenderSceneProjectionMode.isometric,
      orbitProjectionStyle: orbitProjectionStyle,
      planCamera: RenderScenePlanCameraState(
        center: camera.center,
        zoom: 1.0,
      ),
      camera: camera,
      padding: 56.0,
    );

    final targetKinds = visibleKinds ??
        const <String>{
          'wall',
          'door',
          'window',
          'floor',
          'slab',
          'roof',
          'ceiling',
          'stair',
          'column',
          'furniture',
          'room',
        };

    final filteredObjects = scene.objectsForKinds(targetKinds);
    final materialColors = <int, Color>{
      for (final material in scene.materials)
        material.id: _parseMaterialColor(material.displayColor),
    };

    // 4. Collect Triangles and Faces
    final renderedTriangles = <_RenderedTriangle>[];

    for (final object in filteredObjects) {
      final mesh = object.mesh;
      final rawTriangles = <List<RenderScenePoint>>[];

      if (mesh.hasGeometry) {
        for (var i = 0; i + 2 < mesh.indices.length; i += 3) {
          final a = safeMeshPoint(mesh.positions, mesh.indices[i]);
          final b = safeMeshPoint(mesh.positions, mesh.indices[i + 1]);
          final c = safeMeshPoint(mesh.positions, mesh.indices[i + 2]);
          if (a != null && b != null && c != null) {
            rawTriangles.add(<RenderScenePoint>[a, b, c]);
          }
        }
      }

      if (rawTriangles.isEmpty) {
        rawTriangles.addAll(fallbackBoxTriangles(object.bounds));
      }

      for (var tIdx = 0; tIdx < rawTriangles.length; tIdx++) {
        final tri = rawTriangles[tIdx];
        if (tri.length < 3) continue;

        final projected = projection.projectTriangle(tri);
        if (projected.isEmpty) continue;

        // Compute 3D face normal
        final p0 = tri[0];
        final p1 = tri[1];
        final p2 = tri[2];
        final v0 = StyleVector3D(p0.x, p0.y, p0.z);
        final v1 = StyleVector3D(p1.x, p1.y, p1.z);
        final v2 = StyleVector3D(p2.x, p2.y, p2.z);
        final normal = (v1 - v0).cross(v2 - v0).normalized();

        final materialId = tIdx < mesh.triangleMaterialIds.length
            ? mesh.triangleMaterialIds[tIdx]
            : null;
        final baseMaterialColor = materialColors[materialId] ??
            _fallbackObjectColor(object.kindKey);

        final shadedColor = shaderEngine.shadeFace(
          normal: normal,
          originalColor: baseMaterialColor,
          options: options,
          cavityOcclusion: normal.z < -0.1 ? 0.6 : 0.0,
        );

        for (final (a, b, c) in projected) {
          final area = triangleArea(a.screen, b.screen, c.screen).abs();
          if (area < 0.2) continue;

          renderedTriangles.add(
            _RenderedTriangle(
              a: a.screen,
              b: b.screen,
              c: c.screen,
              depth: (a.depth + b.depth + c.depth) / 3.0,
              fillColor: shadedColor,
            ),
          );
        }
      }
    }

    // 5. Painter's Algorithm: Sort back-to-front
    renderedTriangles.sort((t1, t2) => t2.depth.compareTo(t1.depth));

    final path = Path();
    final fillPaint = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    for (final tri in renderedTriangles) {
      fillPaint.color = tri.fillColor;
      path.reset();
      path.moveTo(tri.a.dx, tri.a.dy);
      path.lineTo(tri.b.dx, tri.b.dy);
      path.lineTo(tri.c.dx, tri.c.dy);
      path.close();
      canvas.drawPath(path, fillPaint);
    }

    // 6. Draw Crisp Architectural Feature Edges
    if (options.showEdges) {
      final edgeColor = isBlueprint
          ? const Color(0xFFE0F2FE)
          : options.resolvedEdgeColor;
      final scaleMultiplier = (math.min(width, height) / 800.0).clamp(1.0, 2.5);
      final edgeWidth = options.edgeWidth * scaleMultiplier;

      final edgePaint = Paint()
        ..color = edgeColor
        ..strokeWidth = edgeWidth
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true;

      for (final object in filteredObjects) {
        final mesh = object.mesh;
        if (mesh.hasGeometry) {
          final edges = edgeExtractor.extractFromVertices(
            cacheKey: mesh,
            vertices: mesh.positions
                .map((p) => StyleVector3D(p.x, p.y, p.z))
                .toList(growable: false),
            indices: mesh.indices,
            creaseAngleDegrees: options.creaseAngleDegrees,
          );

          for (final edge in edges) {
            final pStart = projection.project(
              RenderScenePoint(x: edge.start.x, y: edge.start.y, z: edge.start.z),
            );
            final pEnd = projection.project(
              RenderScenePoint(x: edge.end.x, y: edge.end.y, z: edge.end.z),
            );

            // Filter near plane clip
            if (pStart.depth <= -0.99 || pEnd.depth <= -0.99) continue;
            canvas.drawLine(pStart.screen, pEnd.screen, edgePaint);
          }
        } else {
          // Fallback box edges
          final corners = boundsCorners(object.bounds);
          const boxEdgeIndices = <(int, int)>[
            (0, 1), (1, 2), (2, 3), (3, 0),
            (4, 5), (5, 6), (6, 7), (7, 4),
            (0, 5), (1, 6), (2, 7), (3, 4),
          ];

          for (final (i1, i2) in boxEdgeIndices) {
            final p1 = projection.project(corners[i1]);
            final p2 = projection.project(corners[i2]);
            if (p1.depth <= -0.99 || p2.depth <= -0.99) continue;
            canvas.drawLine(p1.screen, p2.screen, edgePaint);
          }
        }
      }
    }

    // 7. Architectural Title Block & Stamp
    _drawArchitecturalTitleBlock(
      canvas: canvas,
      size: targetSize,
      projectName: projectName ?? 'BIM Loyiha',
      cameraLabel: cameraLabel ?? '3D Kamera',
      styleModeLabel: isBlueprint ? 'Moviy Chizma (Blueprint)' : options.mode.label,
      isDark: isBlueprint || options.mode == ArchitecturalRenderMode.clay && options.clayTone == ClayTone.graphite,
    );
  }

  void _drawBlueprintGrid(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = const Color(0x187DD3FC)
      ..strokeWidth = 1.0;

    const step = 48.0;
    for (var x = 0.0; x <= size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (var y = 0.0; y <= size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    // Outer border
    final borderPaint = Paint()
      ..color = const Color(0x447DD3FC)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    canvas.drawRect(
      Rect.fromLTWH(18, 18, size.width - 36, size.height - 36),
      borderPaint,
    );
  }

  void _drawSubtlePaperBorder(Canvas canvas, Size size) {
    final borderPaint = Paint()
      ..color = const Color(0x18000000)
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;
    canvas.drawRect(
      Rect.fromLTWH(16, 16, size.width - 32, size.height - 32),
      borderPaint,
    );
  }

  void _drawArchitecturalTitleBlock({
    required Canvas canvas,
    required Size size,
    required String projectName,
    required String cameraLabel,
    required String styleModeLabel,
    required bool isDark,
  }) {
    const cardWidth = 320.0;
    const cardHeight = 72.0;
    final right = size.width - 24.0;
    final bottom = size.height - 24.0;
    final rect = Rect.fromLTRB(right - cardWidth, bottom - cardHeight, right, bottom);

    // Card background
    final bgPaint = Paint()
      ..color = isDark
          ? const Color(0xDD0B192C)
          : const Color(0xEEFFFFFF)
      ..style = PaintingStyle.fill;
    final borderPaint = Paint()
      ..color = isDark
          ? const Color(0x4438BDF8)
          : const Color(0x330F172A)
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;

    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(6));
    canvas.drawRRect(rrect, bgPaint);
    canvas.drawRRect(rrect, borderPaint);

    final titleStyle = TextStyle(
      color: isDark ? const Color(0xFF38BDF8) : const Color(0xFF0F172A),
      fontSize: 12.0,
      fontWeight: FontWeight.bold,
      letterSpacing: 0.6,
    );

    final subtitleStyle = TextStyle(
      color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
      fontSize: 10.0,
      fontWeight: FontWeight.w500,
    );

    final tp1 = TextPainter(
      text: TextSpan(
        text: 'ARXITEKTURA CHIZMA RENDERI',
        style: titleStyle,
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: cardWidth - 20);

    final tp2 = TextPainter(
      text: TextSpan(
        text: '$projectName • $cameraLabel\nUslub: $styleModeLabel',
        style: subtitleStyle,
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: cardWidth - 20);

    tp1.paint(canvas, Offset(rect.left + 12, rect.top + 8));
    tp2.paint(canvas, Offset(rect.left + 12, rect.top + 28));
  }

  Color _parseMaterialColor(String? colorStr) {
    if (colorStr == null || colorStr.isEmpty) return const Color(0xFFCBD5E1);
    final hex = colorStr.replaceAll('#', '').trim();
    if (hex.length == 6) {
      final val = int.tryParse(hex, radix: 16);
      if (val != null) return Color(0xFF000000 | val);
    }
    return const Color(0xFFCBD5E1);
  }

  Color _fallbackObjectColor(String kind) {
    return switch (kind) {
      'wall' => const Color(0xFFE2E8F0),
      'door' => const Color(0xFFD97706),
      'window' => const Color(0xFFBAE6FD),
      'floor' || 'slab' => const Color(0xFFCBD5E1),
      'roof' => const Color(0xFF94A3B8),
      'stair' => const Color(0xFFE2E8F0),
      _ => const Color(0xFFE2E8F0),
    };
  }
}
