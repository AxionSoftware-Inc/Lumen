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

sealed class _RenderItem {
  double get depth;
}

class _FaceItem extends _RenderItem {
  _FaceItem({
    required this.polygon,
    required this.depth,
    required this.fillColor,
  });

  final List<Offset> polygon;
  @override
  final double depth;
  final Color fillColor;
}

class _EdgeItem extends _RenderItem {
  _EdgeItem({
    required this.start,
    required this.end,
    required this.depth,
  });

  final Offset start;
  final Offset end;
  @override
  final double depth;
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

    final filteredObjects = scene.objects.where((object) {
      if (visibleKinds != null) {
        return visibleKinds.contains(object.kindKey);
      }
      const excludedKinds = <String>{
        'level',
        'room',
        'grid',
        'annotation',
      };
      return !excludedKinds.contains(object.kindKey);
    }).toList(growable: false);

    final materialColors = <int, Color>{
      for (final material in scene.materials)
        material.id: _parseMaterialColor(material.displayColor),
    };

    // 4. Collect Triangles, Faces, and Feature Edges with Backface Culling
    final basis = buildCameraBasis(
      center: camera.center,
      yawRadians: camera.yawRadians,
      pitchRadians: camera.pitchRadians,
      distance: camera.distance,
    );
    final eye = basis.eye;

    final renderItems = <_RenderItem>[];

    for (final object in filteredObjects) {
      final mesh = object.mesh;
      final baseMaterialColor = materialColors[object.mesh.triangleMaterialIds.firstOrNull] ??
          _fallbackObjectColor(object.kindKey);

      if (mesh.hasGeometry) {
        // Render front-facing triangles as solid fills (no internal triangulation diagonals)
        for (var i = 0; i + 2 < mesh.indices.length; i += 3) {
          final a = safeMeshPoint(mesh.positions, mesh.indices[i]);
          final b = safeMeshPoint(mesh.positions, mesh.indices[i + 1]);
          final c = safeMeshPoint(mesh.positions, mesh.indices[i + 2]);
          if (a == null || b == null || c == null) continue;

          final v0 = StyleVector3D(a.x, a.y, a.z);
          final v1 = StyleVector3D(b.x, b.y, b.z);
          final v2 = StyleVector3D(c.x, c.y, c.z);
          final normal = (v1 - v0).cross(v2 - v0).normalized();

          final mx = (a.x + b.x + c.x) / 3.0;
          final my = (a.y + b.y + c.y) / 3.0;
          final mz = (a.z + b.z + c.z) / 3.0;
          final dotVal = normal.x * (mx - eye.x) + normal.y * (my - eye.y) + normal.z * (mz - eye.z);
          if (dotVal >= -0.0001) continue; // backface culling

          final pa = projection.project(a);
          final pb = projection.project(b);
          final pc = projection.project(c);

          if (pa.depth <= 0.05 && pb.depth <= 0.05 && pc.depth <= 0.05) continue;

          final area = triangleArea(pa.screen, pb.screen, pc.screen).abs();
          if (area < 0.2) continue;

          final avgDepth = (pa.depth + pb.depth + pc.depth) / 3.0;
          final materialId = (i ~/ 3) < mesh.triangleMaterialIds.length
              ? mesh.triangleMaterialIds[i ~/ 3]
              : null;
          final color = materialColors[materialId] ?? baseMaterialColor;
          final shadedColor = shaderEngine.shadeFace(
            normal: normal,
            originalColor: color,
            options: options,
            cavityOcclusion: normal.z < -0.1 ? 0.6 : 0.0,
          );

          renderItems.add(
            _FaceItem(
              polygon: <Offset>[pa.screen, pb.screen, pc.screen],
              depth: avgDepth,
              fillColor: shadedColor,
            ),
          );
        }

        // Extract boundary & sharp crease edges only (filters out coplanar triangulation diagonals)
        if (options.showEdges) {
          final edges = edgeExtractor.extractFromVertices(
            cacheKey: mesh,
            vertices: mesh.positions
                .map((p) => StyleVector3D(p.x, p.y, p.z))
                .toList(growable: false),
            indices: mesh.indices,
            creaseAngleDegrees: options.creaseAngleDegrees,
          );

          for (final edge in edges) {
            final p1 = projection.project(RenderScenePoint(x: edge.start.x, y: edge.start.y, z: edge.start.z));
            final p2 = projection.project(RenderScenePoint(x: edge.end.x, y: edge.end.y, z: edge.end.z));

            if (p1.depth <= 0.05 && p2.depth <= 0.05) continue;

            final edgeDepth = (p1.depth + p2.depth) * 0.5;
            // Bias slightly forward to prevent z-fighting against its own face
            renderItems.add(
              _EdgeItem(
                start: p1.screen,
                end: p2.screen,
                depth: edgeDepth - 0.002,
              ),
            );
          }
        }
      } else {
        // Fallback for bounding box BIM elements
        final min = object.bounds.min;
        final max = object.bounds.max;
        if (max.x <= min.x || max.y <= min.y || max.z < min.z) continue;

        final faces = <({
          StyleVector3D normal,
          RenderScenePoint center,
          List<RenderScenePoint> corners,
        })>[
          // Top (+Z)
          (
            normal: const StyleVector3D(0, 0, 1),
            center: RenderScenePoint(x: (min.x + max.x) * 0.5, y: (min.y + max.y) * 0.5, z: max.z),
            corners: <RenderScenePoint>[
              RenderScenePoint(x: min.x, y: min.y, z: max.z),
              RenderScenePoint(x: max.x, y: min.y, z: max.z),
              RenderScenePoint(x: max.x, y: max.y, z: max.z),
              RenderScenePoint(x: min.x, y: max.y, z: max.z),
            ],
          ),
          // Bottom (-Z)
          (
            normal: const StyleVector3D(0, 0, -1),
            center: RenderScenePoint(x: (min.x + max.x) * 0.5, y: (min.y + max.y) * 0.5, z: min.z),
            corners: <RenderScenePoint>[
              RenderScenePoint(x: min.x, y: max.y, z: min.z),
              RenderScenePoint(x: max.x, y: max.y, z: min.z),
              RenderScenePoint(x: max.x, y: min.y, z: min.z),
              RenderScenePoint(x: min.x, y: min.y, z: min.z),
            ],
          ),
          // Front (-Y)
          (
            normal: const StyleVector3D(0, -1, 0),
            center: RenderScenePoint(x: (min.x + max.x) * 0.5, y: min.y, z: (min.z + max.z) * 0.5),
            corners: <RenderScenePoint>[
              RenderScenePoint(x: min.x, y: min.y, z: min.z),
              RenderScenePoint(x: max.x, y: min.y, z: min.z),
              RenderScenePoint(x: max.x, y: min.y, z: max.z),
              RenderScenePoint(x: min.x, y: min.y, z: max.z),
            ],
          ),
          // Back (+Y)
          (
            normal: const StyleVector3D(0, 1, 0),
            center: RenderScenePoint(x: (min.x + max.x) * 0.5, y: max.y, z: (min.z + max.z) * 0.5),
            corners: <RenderScenePoint>[
              RenderScenePoint(x: max.x, y: max.y, z: min.z),
              RenderScenePoint(x: min.x, y: max.y, z: min.z),
              RenderScenePoint(x: min.x, y: max.y, z: max.z),
              RenderScenePoint(x: max.x, y: max.y, z: max.z),
            ],
          ),
          // Left (-X)
          (
            normal: const StyleVector3D(-1, 0, 0),
            center: RenderScenePoint(x: min.x, y: (min.y + max.y) * 0.5, z: (min.z + max.z) * 0.5),
            corners: <RenderScenePoint>[
              RenderScenePoint(x: min.x, y: max.y, z: min.z),
              RenderScenePoint(x: min.x, y: min.y, z: min.z),
              RenderScenePoint(x: min.x, y: min.y, z: max.z),
              RenderScenePoint(x: min.x, y: max.y, z: max.z),
            ],
          ),
          // Right (+X)
          (
            normal: const StyleVector3D(1, 0, 0),
            center: RenderScenePoint(x: max.x, y: (min.y + max.y) * 0.5, z: (min.z + max.z) * 0.5),
            corners: <RenderScenePoint>[
              RenderScenePoint(x: max.x, y: min.y, z: min.z),
              RenderScenePoint(x: max.x, y: max.y, z: min.z),
              RenderScenePoint(x: max.x, y: max.y, z: max.z),
              RenderScenePoint(x: max.x, y: min.y, z: max.z),
            ],
          ),
        ];

        for (final face in faces) {
          final toEyeX = face.center.x - eye.x;
          final toEyeY = face.center.y - eye.y;
          final toEyeZ = face.center.z - eye.z;
          final dotVal = face.normal.x * toEyeX + face.normal.y * toEyeY + face.normal.z * toEyeZ;
          // Backface culling: skip faces facing away from camera
          if (dotVal >= -0.0001) continue;

          final p0 = projection.project(face.corners[0]);
          final p1 = projection.project(face.corners[1]);
          final p2 = projection.project(face.corners[2]);
          final p3 = projection.project(face.corners[3]);

          if (p0.depth <= 0.05 && p1.depth <= 0.05 && p2.depth <= 0.05 && p3.depth <= 0.05) {
            continue;
          }

          final avgDepth = (p0.depth + p1.depth + p2.depth + p3.depth) * 0.25;
          final shadedColor = shaderEngine.shadeFace(
            normal: face.normal,
            originalColor: baseMaterialColor,
            options: options,
            cavityOcclusion: face.normal.z < -0.1 ? 0.6 : 0.0,
          );

          renderItems.add(
            _FaceItem(
              polygon: <Offset>[p0.screen, p1.screen, p2.screen, p3.screen],
              depth: avgDepth,
              fillColor: shadedColor,
            ),
          );

          if (options.showEdges) {
            final edgeD = avgDepth - 0.002;
            renderItems.add(_EdgeItem(start: p0.screen, end: p1.screen, depth: edgeD));
            renderItems.add(_EdgeItem(start: p1.screen, end: p2.screen, depth: edgeD));
            renderItems.add(_EdgeItem(start: p2.screen, end: p3.screen, depth: edgeD));
            renderItems.add(_EdgeItem(start: p3.screen, end: p0.screen, depth: edgeD));
          }
        }
      }
    }

    // 5. Painter's Algorithm: Sort back-to-front by depth
    renderItems.sort((a, b) => b.depth.compareTo(a.depth));

    final path = Path();
    final fillPaint = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final edgeColor = isBlueprint
        ? const Color(0xFFE0F2FE)
        : options.resolvedEdgeColor;
    final baseDim = math.min(width, height);
    final scaleMultiplier = (baseDim / 1080.0);
    final edgeWidth = (options.edgeWidth * scaleMultiplier).clamp(1.0, 16.0);

    final edgePaint = Paint()
      ..color = edgeColor
      ..strokeWidth = edgeWidth
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    for (final item in renderItems) {
      if (item is _FaceItem) {
        if (item.polygon.length < 3) continue;
        path.reset();
        path.moveTo(item.polygon[0].dx, item.polygon[0].dy);
        for (var i = 1; i < item.polygon.length; i++) {
          path.lineTo(item.polygon[i].dx, item.polygon[i].dy);
        }
        path.close();

        // 1. Draw solid, opaque face fill (occludes any farther geometry behind it!)
        fillPaint.color = item.fillColor;
        canvas.drawPath(path, fillPaint);
      } else if (item is _EdgeItem && options.showEdges) {
        final dx = item.end.dx - item.start.dx;
        final dy = item.end.dy - item.start.dy;
        // Suppress microscopic subpixel segments (less than 0.6px length) which cause noise & shimmer
        if ((dx * dx + dy * dy) < 0.36) continue;

        canvas.drawLine(item.start, item.end, edgePaint);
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
    final scale = (size.height / 1080.0).clamp(1.0, 8.0);
    final gridPaint = Paint()
      ..color = const Color(0x187DD3FC)
      ..strokeWidth = 1.0 * scale;

    final step = 48.0 * scale;
    for (var x = 0.0; x <= size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (var y = 0.0; y <= size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    // Outer border
    final borderPaint = Paint()
      ..color = const Color(0x447DD3FC)
      ..strokeWidth = 1.5 * scale
      ..style = PaintingStyle.stroke;
    canvas.drawRect(
      Rect.fromLTWH(18 * scale, 18 * scale, size.width - 36 * scale, size.height - 36 * scale),
      borderPaint,
    );
  }

  void _drawSubtlePaperBorder(Canvas canvas, Size size) {
    final scale = (size.height / 1080.0).clamp(1.0, 8.0);
    final borderPaint = Paint()
      ..color = const Color(0x18000000)
      ..strokeWidth = 1.0 * scale
      ..style = PaintingStyle.stroke;
    canvas.drawRect(
      Rect.fromLTWH(16 * scale, 16 * scale, size.width - 32 * scale, size.height - 32 * scale),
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
    final scale = (size.height / 1080.0).clamp(1.0, 8.0);
    final cardWidth = 320.0 * scale;
    final cardHeight = 72.0 * scale;
    final right = size.width - (24.0 * scale);
    final bottom = size.height - (24.0 * scale);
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
      ..strokeWidth = 1.2 * scale
      ..style = PaintingStyle.stroke;

    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(6 * scale));
    canvas.drawRRect(rrect, bgPaint);
    canvas.drawRRect(rrect, borderPaint);

    final titleStyle = TextStyle(
      color: isDark ? const Color(0xFF38BDF8) : const Color(0xFF0F172A),
      fontSize: 12.0 * scale,
      fontWeight: FontWeight.bold,
      letterSpacing: 0.6 * scale,
    );

    final subtitleStyle = TextStyle(
      color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
      fontSize: 10.0 * scale,
      fontWeight: FontWeight.w500,
    );

    final tp1 = TextPainter(
      text: TextSpan(
        text: 'ARXITEKTURA CHIZMA RENDERI',
        style: titleStyle,
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: cardWidth - (20 * scale));

    final tp2 = TextPainter(
      text: TextSpan(
        text: '$projectName • $cameraLabel\nUslub: $styleModeLabel',
        style: subtitleStyle,
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: cardWidth - (20 * scale));

    tp1.paint(canvas, Offset(rect.left + (12 * scale), rect.top + (8 * scale)));
    tp2.paint(canvas, Offset(rect.left + (12 * scale), rect.top + (28 * scale)));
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
      'column' || 'beam' => const Color(0xFF94A3B8),
      'furniture' || 'casework' => const Color(0xFFD97706),
      'proxy' => const Color(0xFF64748B),
      'genericmodel' => const Color(0xFF475569),
      'plumbingfixture' => const Color(0xFFF1F5F9),
      'lightingfixture' => const Color(0xFFFDE047),
      _ => const Color(0xFFCBD5E1),
    };
  }
}
