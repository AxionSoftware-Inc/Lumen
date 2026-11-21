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

class _FaceItem {
  _FaceItem({
    required this.polygon,
    required this.depth,
    required this.fillColor,
  });

  final List<Offset> polygon;
  final double depth;
  final Color fillColor;
}

class _EdgeCandidate {
  _EdgeCandidate({
    required this.start,
    required this.end,
    required this.mid,
    required this.depth,
    required this.objectId,
    required this.kind,
  });

  final Offset start;
  final Offset end;
  final Offset mid;
  final double depth;
  final int objectId;
  final String kind;
}

class _OcclusionFace {
  _OcclusionFace({
    required this.bounds,
    required this.minDepth,
    required this.pA,
    required this.pB,
    required this.pC,
    required this.zA,
    required this.zB,
    required this.zC,
  });

  final Rect bounds;
  final double minDepth;
  final Offset pA;
  final Offset pB;
  final Offset pC;
  final double zA;
  final double zB;
  final double zC;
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

    final lightVecRaw = options.normalizedLightVector;
    final lightDir = StyleVector3D(lightVecRaw[0], lightVecRaw[1], lightVecRaw[2]);

    final shadowCasters = options.castShadows
        ? filteredObjects.where((obj) {
            final kind = obj.kindKey;
            return kind == 'roof' || kind == 'slab' || kind == 'wall' || kind == 'floor';
          }).toList(growable: false)
        : const <RenderSceneObject>[];

    // --- Pass 1: Solid Faces (Surface Shading & Scene Geometry) ---
    final solidFaces = <_FaceItem>[];

    // Track per-object geometry and bounding envelopes for hierarchical occlusion
    final objectFaces = <int, List<_OcclusionFace>>{};
    final objectMinDepth = <int, double>{};
    final objectScreenBounds = <int, Rect>{};

    for (var objIdx = 0; objIdx < filteredObjects.length; objIdx++) {
      final object = filteredObjects[objIdx];
      if (object.kindKey == 'site' || object.metadata['is_ground_plane'] == true) {
        continue;
      }
      final objId = objIdx;

      final mesh = object.mesh;
      final baseMaterialColor = materialColors[object.mesh.triangleMaterialIds.firstOrNull] ??
          _fallbackObjectColor(object.kindKey);

      final faces = <_OcclusionFace>[];
      var oMinD = double.infinity;
      double? minX, maxX, minY, maxY;

      if (mesh.hasGeometry) {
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

          final minD = math.min(pa.depth, math.min(pb.depth, pc.depth));
          final avgDepth = (pa.depth + pb.depth + pc.depth) / 3.0;
          if (minD < oMinD) oMinD = minD;

          final poly = <Offset>[pa.screen, pb.screen, pc.screen];
          var fMinX = poly[0].dx, fMaxX = poly[0].dx, fMinY = poly[0].dy, fMaxY = poly[0].dy;
          for (final p in poly) {
            if (p.dx < fMinX) fMinX = p.dx;
            if (p.dx > fMaxX) fMaxX = p.dx;
            if (p.dy < fMinY) fMinY = p.dy;
            if (p.dy > fMaxY) fMaxY = p.dy;
          }

          if (minX == null || fMinX < minX) minX = fMinX;
          if (maxX == null || fMaxX > maxX) maxX = fMaxX;
          if (minY == null || fMinY < minY) minY = fMinY;
          if (maxY == null || fMaxY > maxY) maxY = fMaxY;

          final materialId = (i ~/ 3) < mesh.triangleMaterialIds.length
              ? mesh.triangleMaterialIds[i ~/ 3]
              : null;
          final color = materialColors[materialId] ?? baseMaterialColor;
          final dotLight = normal.dot(lightDir);
          final inCastShadow = options.castShadows &&
              dotLight > 0.001 &&
              _isPointInCastShadow(
                RenderScenePoint(x: mx, y: my, z: mz),
                lightDir,
                shadowCasters,
                selfObjectId: objId,
                filteredObjects: filteredObjects,
              );

          final shadedColor = shaderEngine.shadeFace(
            normal: normal,
            originalColor: color,
            options: options,
            cavityOcclusion: normal.z < -0.1 ? 0.6 : 0.0,
            inShadow: inCastShadow,
          );

          solidFaces.add(
            _FaceItem(
              polygon: poly,
              depth: avgDepth,
              fillColor: shadedColor,
            ),
          );

          faces.add(_OcclusionFace(
            bounds: Rect.fromLTRB(fMinX, fMinY, fMaxX, fMaxY),
            minDepth: minD,
            pA: pa.screen,
            pB: pb.screen,
            pC: pc.screen,
            zA: pa.depth,
            zB: pb.depth,
            zC: pc.depth,
          ));
        }
      } else {
        // Fallback for bounding box BIM elements
        final min = object.bounds.min;
        final max = object.bounds.max;
        if (max.x > min.x && max.y > min.y && max.z >= min.z) {
          final boxFaces = <({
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

          for (final face in boxFaces) {
            final toEyeX = face.center.x - eye.x;
            final toEyeY = face.center.y - eye.y;
            final toEyeZ = face.center.z - eye.z;
            final dotVal = face.normal.x * toEyeX + face.normal.y * toEyeY + face.normal.z * toEyeZ;
            if (dotVal >= -0.0001) continue;

            final p0 = projection.project(face.corners[0]);
            final p1 = projection.project(face.corners[1]);
            final p2 = projection.project(face.corners[2]);
            final p3 = projection.project(face.corners[3]);

            if (p0.depth <= 0.05 && p1.depth <= 0.05 && p2.depth <= 0.05 && p3.depth <= 0.05) {
              continue;
            }

            final minD = math.min(math.min(p0.depth, p1.depth), math.min(p2.depth, p3.depth));
            final avgDepth = (p0.depth + p1.depth + p2.depth + p3.depth) * 0.25;
            if (minD < oMinD) oMinD = minD;

            final poly = <Offset>[p0.screen, p1.screen, p2.screen, p3.screen];
            var fMinX = poly[0].dx, fMaxX = poly[0].dx, fMinY = poly[0].dy, fMaxY = poly[0].dy;
            for (final p in poly) {
              if (p.dx < fMinX) fMinX = p.dx;
              if (p.dx > fMaxX) fMaxX = p.dx;
              if (p.dy < fMinY) fMinY = p.dy;
              if (p.dy > fMaxY) fMaxY = p.dy;
            }

            if (minX == null || fMinX < minX) minX = fMinX;
            if (maxX == null || fMaxX > maxX) maxX = fMaxX;
            if (minY == null || fMinY < minY) minY = fMinY;
            if (maxY == null || fMaxY > maxY) maxY = fMaxY;

            final dotLight = face.normal.dot(lightDir);
            final inCastShadow = options.castShadows &&
                dotLight > 0.001 &&
                _isPointInCastShadow(
                  face.center,
                  lightDir,
                  shadowCasters,
                  selfObjectId: objId,
                  filteredObjects: filteredObjects,
                );

            final shadedColor = shaderEngine.shadeFace(
              normal: face.normal,
              originalColor: baseMaterialColor,
              options: options,
              cavityOcclusion: face.normal.z < -0.1 ? 0.6 : 0.0,
              inShadow: inCastShadow,
            );

            solidFaces.add(
              _FaceItem(
                polygon: poly,
                depth: avgDepth,
                fillColor: shadedColor,
              ),
            );

            final t1Bounds = Rect.fromLTRB(
              math.min(p0.screen.dx, math.min(p1.screen.dx, p2.screen.dx)),
              math.min(p0.screen.dy, math.min(p1.screen.dy, p2.screen.dy)),
              math.max(p0.screen.dx, math.max(p1.screen.dx, p2.screen.dx)),
              math.max(p0.screen.dy, math.max(p1.screen.dy, p2.screen.dy)),
            );
            final t2Bounds = Rect.fromLTRB(
              math.min(p0.screen.dx, math.min(p2.screen.dx, p3.screen.dx)),
              math.min(p0.screen.dy, math.min(p2.screen.dy, p3.screen.dy)),
              math.max(p0.screen.dx, math.max(p2.screen.dx, p3.screen.dx)),
              math.max(p0.screen.dy, math.max(p2.screen.dy, p3.screen.dy)),
            );
            faces.add(_OcclusionFace(
              bounds: t1Bounds,
              minDepth: math.min(p0.depth, math.min(p1.depth, p2.depth)),
              pA: p0.screen,
              pB: p1.screen,
              pC: p2.screen,
              zA: p0.depth,
              zB: p1.depth,
              zC: p2.depth,
            ));
            faces.add(_OcclusionFace(
              bounds: t2Bounds,
              minDepth: math.min(p0.depth, math.min(p2.depth, p3.depth)),
              pA: p0.screen,
              pB: p2.screen,
              pC: p3.screen,
              zA: p0.depth,
              zB: p2.depth,
              zC: p3.depth,
            ));
          }
        }
      }

      if (faces.isNotEmpty && minX != null) {
        objectFaces[objId] = faces;
        objectMinDepth[objId] = oMinD;
        objectScreenBounds[objId] = Rect.fromLTRB(minX, minY!, maxX!, maxY!);
      }
    }

    // --- Pass 0.8: Ground Plane & Directional Cast Shadows ---
    if (options.groundShadows && options.shadowIntensity > 0.01) {
      _drawGroundPlaneAndShadows(
        canvas: canvas,
        targetSize: targetSize,
        scene: scene,
        projection: projection,
        lightDir: lightDir,
        filteredObjects: filteredObjects,
        options: options,
        isBlueprint: isBlueprint,
      );
    }

    // Sort solid faces back-to-front and draw opaque building surfaces (Pass 1)
    solidFaces.sort((a, b) => b.depth.compareTo(a.depth));

    final path = Path();
    final fillPaint = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    for (final face in solidFaces) {
      if (face.polygon.length < 3) continue;
      path.reset();
      path.moveTo(face.polygon[0].dx, face.polygon[0].dy);
      for (var i = 1; i < face.polygon.length; i++) {
        path.lineTo(face.polygon[i].dx, face.polygon[i].dy);
      }
      path.close();

      fillPaint.color = face.fillColor;
      canvas.drawPath(path, fillPaint);
    }

    // --- Pass 2: Feature Edges & Line Work with Hierarchical Occlusion ---
    if (options.showEdges) {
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

      final allCandidateEdges = <_EdgeCandidate>[];

      void addCandidateEdge({
        required Offset p1,
        required Offset p2,
        required double d1,
        required double d2,
        required int objectId,
        required String kind,
      }) {
        final dx = p2.dx - p1.dx;
        final dy = p2.dy - p1.dy;
        final lenSq = dx * dx + dy * dy;
        if (lenSq < 0.36) return;

        final len = math.sqrt(lenSq);
        if (len <= 20.0) {
          allCandidateEdges.add(_EdgeCandidate(
            start: p1,
            end: p2,
            mid: Offset((p1.dx + p2.dx) * 0.5, (p1.dy + p2.dy) * 0.5),
            depth: (d1 + d2) * 0.5,
            objectId: objectId,
            kind: kind,
          ));
          return;
        }

        final steps = (len / 16.0).ceil().clamp(2, 32);
        for (var s = 0; s < steps; s++) {
          final t0 = s / steps;
          final t1 = (s + 1) / steps;
          final s0 = Offset(p1.dx + dx * t0, p1.dy + dy * t0);
          final s1 = Offset(p1.dx + dx * t1, p1.dy + dy * t1);
          final z0 = d1 + (d2 - d1) * t0;
          final z1 = d1 + (d2 - d1) * t1;
          allCandidateEdges.add(_EdgeCandidate(
            start: s0,
            end: s1,
            mid: Offset((s0.dx + s1.dx) * 0.5, (s0.dy + s1.dy) * 0.5),
            depth: (z0 + z1) * 0.5,
            objectId: objectId,
            kind: kind,
          ));
        }
      }

      for (var objIdx = 0; objIdx < filteredObjects.length; objIdx++) {
        final object = filteredObjects[objIdx];
        if (object.kindKey == 'site' || object.metadata['is_ground_plane'] == true) {
          continue;
        }
        final objId = objIdx;
        final mesh = object.mesh;

        if (object.featureEdges.isNotEmpty) {
          for (final fe in object.featureEdges) {
            if (!fe.isFinite) continue;
            final p1 = projection.project(fe.start);
            final p2 = projection.project(fe.end);
            if (p1.depth <= 0.05 && p2.depth <= 0.05) continue;

            addCandidateEdge(
              p1: p1.screen,
              p2: p2.screen,
              d1: p1.depth,
              d2: p2.depth,
              objectId: objId,
              kind: object.kindKey,
            );
          }
        } else if (mesh.hasGeometry) {
          final effectiveCreaseAngle = math.min(options.creaseAngleDegrees, 20.0);
          final edges = edgeExtractor.extractFromVertices(
            cacheKey: mesh,
            vertices: mesh.positions
                .map((p) => StyleVector3D(p.x, p.y, p.z))
                .toList(growable: false),
            indices: mesh.indices,
            creaseAngleDegrees: effectiveCreaseAngle,
          );

          for (final edge in edges) {
            final midX = (edge.start.x + edge.end.x) * 0.5;
            final midY = (edge.start.y + edge.end.y) * 0.5;
            final midZ = (edge.start.z + edge.end.z) * 0.5;
            final vx = midX - eye.x;
            final vy = midY - eye.y;
            final vz = midZ - eye.z;
            if (edge.normalA != null) {
              final dotA = edge.normalA!.x * vx + edge.normalA!.y * vy + edge.normalA!.z * vz;
              if (edge.normalB == null) {
                // Boundary edge whose single face points away from camera
                if (dotA >= 0.0001) continue;
              } else {
                final dotB = edge.normalB!.x * vx + edge.normalB!.y * vy + edge.normalB!.z * vz;
                if (dotA >= 0.0001 && dotB >= 0.0001) {
                  // Both adjacent faces point away from the camera
                  continue;
                }
              }
            }

            final p1 = projection.project(RenderScenePoint(x: edge.start.x, y: edge.start.y, z: edge.start.z));
            final p2 = projection.project(RenderScenePoint(x: edge.end.x, y: edge.end.y, z: edge.end.z));

            if (p1.depth <= 0.05 && p2.depth <= 0.05) continue;

            addCandidateEdge(
              p1: p1.screen,
              p2: p2.screen,
              d1: p1.depth,
              d2: p2.depth,
              objectId: objId,
              kind: object.kindKey,
            );
          }
        } else {
          // Bounding box edges fallback
          final min = object.bounds.min;
          final max = object.bounds.max;
          if (max.x > min.x && max.y > min.y && max.z >= min.z) {
            final corners = <RenderScenePoint>[
              RenderScenePoint(x: min.x, y: min.y, z: min.z),
              RenderScenePoint(x: max.x, y: min.y, z: min.z),
              RenderScenePoint(x: max.x, y: max.y, z: min.z),
              RenderScenePoint(x: min.x, y: max.y, z: min.z),
              RenderScenePoint(x: min.x, y: min.y, z: max.z),
              RenderScenePoint(x: max.x, y: min.y, z: max.z),
              RenderScenePoint(x: max.x, y: max.y, z: max.z),
              RenderScenePoint(x: min.x, y: max.y, z: max.z),
            ];
            const boxEdgeIndices = <(int, int)>[
              (0, 1), (1, 2), (2, 3), (3, 0),
              (4, 5), (5, 6), (6, 7), (7, 4),
              (0, 4), (1, 5), (2, 6), (3, 7),
            ];
            for (final (idx1, idx2) in boxEdgeIndices) {
              final p1 = projection.project(corners[idx1]);
              final p2 = projection.project(corners[idx2]);
              if (p1.depth <= 0.05 && p2.depth <= 0.05) continue;

              addCandidateEdge(
                p1: p1.screen,
                p2: p2.screen,
                d1: p1.depth,
                d2: p2.depth,
                objectId: objId,
                kind: object.kindKey,
              );
            }
          }
        }
      }

      final candidateObjectIds = objectFaces.keys.toList(growable: false);

      for (final edge in allCandidateEdges) {
        if (_isEdgeOccluded(
          edge: edge,
          candidateObjectIds: candidateObjectIds,
          objectMinDepth: objectMinDepth,
          objectScreenBounds: objectScreenBounds,
          objectFaces: objectFaces,
        )) {
          continue;
        }

        canvas.drawLine(edge.start, edge.end, edgePaint);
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
      'site' || 'ground' => const Color(0xFFDCE1E3),
      _ => const Color(0xFFCBD5E1),
    };
  }

  void _drawGroundPlaneAndShadows({
    required Canvas canvas,
    required Size targetSize,
    required RenderScene scene,
    required RenderSceneProjection projection,
    required StyleVector3D lightDir,
    required List<RenderSceneObject> filteredObjects,
    required ArchitecturalStyleOptions options,
    required bool isBlueprint,
  }) {
    if (scene.objects.isEmpty) return;

    // Locate the scene's ground plane object (if present)
    final groundObj = filteredObjects.where((o) =>
        o.kindKey == 'site' ||
        o.elementId == 999999 ||
        o.metadata['is_ground_plane'] == true).firstOrNull;

    final zGround = (groundObj?.metadata['elevation'] as num?)?.toDouble() ??
        groundObj?.bounds.max.z ??
        (scene.bounds.min.z - 0.005);

    final lz = lightDir.z.abs().clamp(0.15, 1.0);
    final lx = lightDir.x;
    final ly = lightDir.y;

    final scaleMultiplier = (targetSize.width / 1280.0).clamp(0.5, 4.0);

    // 1. Draw the physical ground surface polygon (if ground object is present in scene)
    if (groundObj != null) {
      final gMinX = groundObj.bounds.min.x;
      final gMaxX = groundObj.bounds.max.x;
      final gMinY = groundObj.bounds.min.y;
      final gMaxY = groundObj.bounds.max.y;

      final gp0 = projection.project(RenderScenePoint(x: gMinX, y: gMinY, z: zGround));
      final gp1 = projection.project(RenderScenePoint(x: gMaxX, y: gMinY, z: zGround));
      final gp2 = projection.project(RenderScenePoint(x: gMaxX, y: gMaxY, z: zGround));
      final gp3 = projection.project(RenderScenePoint(x: gMinX, y: gMaxY, z: zGround));

      if (gp0.depth > 0.05 && gp1.depth > 0.05 && gp2.depth > 0.05 && gp3.depth > 0.05) {
        final groundPath = Path()
          ..moveTo(gp0.screen.dx, gp0.screen.dy)
          ..lineTo(gp1.screen.dx, gp1.screen.dy)
          ..lineTo(gp2.screen.dx, gp2.screen.dy)
          ..lineTo(gp3.screen.dx, gp3.screen.dy)
          ..close();

        final customColorHex = groundObj.metadata['material_color']?.toString();
        final customColor = customColorHex != null ? _parseMaterialColor(customColorHex) : null;
        final groundSurfaceColor = customColor ??
            (isBlueprint
                ? const Color(0xFF0F264A)
                : options.mode == ArchitecturalRenderMode.hiddenLine
                    ? const Color(0xFFF8FAFC)
                    : const Color(0xFFE2E8F0));

        final groundSurfacePaint = Paint()
          ..style = PaintingStyle.fill
          ..isAntiAlias = true
          ..color = groundSurfaceColor;
        canvas.drawPath(groundPath, groundSurfacePaint);

        final perimeterPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0 * scaleMultiplier
          ..isAntiAlias = true
          ..color = (isBlueprint ? const Color(0x557DD3FC) : const Color(0x33475569));
        canvas.drawPath(groundPath, perimeterPaint);
      }
    }

    if (!options.groundShadows || options.shadowIntensity <= 0.01) return;

    // 2. Soft Ambient Contact Shadow under building base footprint
    final contactPath = Path();
    for (final object in filteredObjects) {
      if (object.elementId == groundObj?.elementId || object.metadata['is_ground_plane'] == true) continue;
      final kind = object.kindKey;
      if (kind != 'wall' && kind != 'slab' && kind != 'floor' && kind != 'column') continue;
      final bounds = object.bounds;
      if (bounds.min.z > scene.bounds.min.z + 1.2) continue;

      final p0 = projection.project(RenderScenePoint(x: bounds.min.x, y: bounds.min.y, z: zGround));
      final p1 = projection.project(RenderScenePoint(x: bounds.max.x, y: bounds.min.y, z: zGround));
      final p2 = projection.project(RenderScenePoint(x: bounds.max.x, y: bounds.max.y, z: zGround));
      final p3 = projection.project(RenderScenePoint(x: bounds.min.x, y: bounds.max.y, z: zGround));

      if (p0.depth > 0.05 && p1.depth > 0.05 && p2.depth > 0.05 && p3.depth > 0.05) {
        contactPath.moveTo(p0.screen.dx, p0.screen.dy);
        contactPath.lineTo(p1.screen.dx, p1.screen.dy);
        contactPath.lineTo(p2.screen.dx, p2.screen.dy);
        contactPath.lineTo(p3.screen.dx, p3.screen.dy);
        contactPath.close();
      }
    }

    final contactShadowAlpha = (options.shadowIntensity * 0.45).clamp(0.08, 0.65);
    final contactPaint = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = true
      ..color = (isBlueprint ? const Color(0xFF030A1A) : const Color(0xFF0F172A))
          .withValues(alpha: contactShadowAlpha)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 2.5 * scaleMultiplier);
    canvas.drawPath(contactPath, contactPaint);

    // 3. Directional Cast Sun Shadow on Ground Plane
    final shadowPath = Path();

    RenderScenePoint? projectVertexToGround(RenderScenePoint p) {
      final dist = (p.z - zGround) / lz;
      if (dist < 0) return null;
      return RenderScenePoint(
        x: p.x - lx * dist,
        y: p.y - ly * dist,
        z: zGround,
      );
    }

    for (final object in filteredObjects) {
      if (object.elementId == groundObj?.elementId || object.metadata['is_ground_plane'] == true) continue;
      final kind = object.kindKey;
      final isCaster = kind == 'roof' || kind == 'slab' || kind == 'floor' || kind == 'wall' || kind == 'column';
      if (!isCaster) continue;

      final mesh = object.mesh;
      if (mesh.hasGeometry) {
        for (var i = 0; i + 2 < mesh.indices.length; i += 3) {
          final a = safeMeshPoint(mesh.positions, mesh.indices[i]);
          final b = safeMeshPoint(mesh.positions, mesh.indices[i + 1]);
          final c = safeMeshPoint(mesh.positions, mesh.indices[i + 2]);
          if (a == null || b == null || c == null) continue;

          final v0 = StyleVector3D(a.x, a.y, a.z);
          final v1 = StyleVector3D(b.x, b.y, b.z);
          final v2 = StyleVector3D(c.x, c.y, c.z);
          final normal = (v1 - v0).cross(v2 - v0).normalized();

          final dotSun = normal.dot(lightDir);
          if (dotSun < -0.05) continue;

          final ga = projectVertexToGround(a);
          final gb = projectVertexToGround(b);
          final gc = projectVertexToGround(c);
          if (ga == null || gb == null || gc == null) continue;

          final pa = projection.project(ga);
          final pb = projection.project(gb);
          final pc = projection.project(gc);

          if (pa.depth <= 0.05 && pb.depth <= 0.05 && pc.depth <= 0.05) continue;

          shadowPath.moveTo(pa.screen.dx, pa.screen.dy);
          shadowPath.lineTo(pb.screen.dx, pb.screen.dy);
          shadowPath.lineTo(pc.screen.dx, pc.screen.dy);
          shadowPath.close();
        }
      } else {
        final min = object.bounds.min;
        final max = object.bounds.max;
        final topCorners = [
          RenderScenePoint(x: min.x, y: min.y, z: max.z),
          RenderScenePoint(x: max.x, y: min.y, z: max.z),
          RenderScenePoint(x: max.x, y: max.y, z: max.z),
          RenderScenePoint(x: min.x, y: max.y, z: max.z),
        ];
        final projectedCorners = topCorners.map(projectVertexToGround).whereType<RenderScenePoint>().toList();
        if (projectedCorners.length == 4) {
          final p0 = projection.project(projectedCorners[0]);
          final p1 = projection.project(projectedCorners[1]);
          final p2 = projection.project(projectedCorners[2]);
          final p3 = projection.project(projectedCorners[3]);
          if (p0.depth > 0.05 && p1.depth > 0.05 && p2.depth > 0.05 && p3.depth > 0.05) {
            shadowPath.moveTo(p0.screen.dx, p0.screen.dy);
            shadowPath.lineTo(p1.screen.dx, p1.screen.dy);
            shadowPath.lineTo(p2.screen.dx, p2.screen.dy);
            shadowPath.lineTo(p3.screen.dx, p3.screen.dy);
            shadowPath.close();
          }
        }
      }
    }

    final castShadowAlpha = (options.shadowIntensity * 0.40).clamp(0.05, 0.75);
    final castShadowPaint = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = true
      ..color = (isBlueprint ? const Color(0xFF020617) : const Color(0xFF1E293B))
          .withValues(alpha: castShadowAlpha)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 3.5 * scaleMultiplier);
    canvas.drawPath(shadowPath, castShadowPaint);
  }

  bool _isPointInCastShadow(
    RenderScenePoint point,
    StyleVector3D lightDir,
    List<RenderSceneObject> shadowCasters, {
    required int selfObjectId,
    required List<RenderSceneObject> filteredObjects,
  }) {
    final ox = point.x;
    final oy = point.y;
    final oz = point.z;
    final dx = lightDir.x;
    final dy = lightDir.y;
    final dz = lightDir.z;

    for (final caster in shadowCasters) {
      if (caster.bounds.max.z < oz + 0.02) continue;

      final casterIndex = filteredObjects.indexOf(caster);
      if (casterIndex == selfObjectId) continue;

      if (_rayIntersectsAABB(
        ox: ox,
        oy: oy,
        oz: oz,
        dx: dx,
        dy: dy,
        dz: dz,
        bounds: caster.bounds,
      )) {
        return true;
      }
    }
    return false;
  }

  bool _rayIntersectsAABB({
    required double ox,
    required double oy,
    required double oz,
    required double dx,
    required double dy,
    required double dz,
    required RenderSceneBounds bounds,
    double maxDistance = 250.0,
  }) {
    double tmin = 0.005;
    double tmax = maxDistance;

    if (dx.abs() > 1e-7) {
      final invD = 1.0 / dx;
      var t1 = (bounds.min.x - ox) * invD;
      var t2 = (bounds.max.x - ox) * invD;
      if (t1 > t2) { final tmp = t1; t1 = t2; t2 = tmp; }
      tmin = math.max(tmin, t1);
      tmax = math.min(tmax, t2);
      if (tmin > tmax) return false;
    } else {
      if (ox < bounds.min.x || ox > bounds.max.x) return false;
    }

    if (dy.abs() > 1e-7) {
      final invD = 1.0 / dy;
      var t1 = (bounds.min.y - oy) * invD;
      var t2 = (bounds.max.y - oy) * invD;
      if (t1 > t2) { final tmp = t1; t1 = t2; t2 = tmp; }
      tmin = math.max(tmin, t1);
      tmax = math.min(tmax, t2);
      if (tmin > tmax) return false;
    } else {
      if (oy < bounds.min.y || oy > bounds.max.y) return false;
    }

    if (dz.abs() > 1e-7) {
      final invD = 1.0 / dz;
      var t1 = (bounds.min.z - oz) * invD;
      var t2 = (bounds.max.z - oz) * invD;
      if (t1 > t2) { final tmp = t1; t1 = t2; t2 = tmp; }
      tmin = math.max(tmin, t1);
      tmax = math.min(tmax, t2);
      if (tmin > tmax) return false;
    } else {
      if (oz < bounds.min.z || oz > bounds.max.z) return false;
    }

    return tmax >= tmin && tmin < maxDistance;
  }
}

bool _isEdgeOccluded({
  required _EdgeCandidate edge,
  required List<int> candidateObjectIds,
  required Map<int, double> objectMinDepth,
  required Map<int, Rect> objectScreenBounds,
  required Map<int, List<_OcclusionFace>> objectFaces,
}) {
  final mid = edge.mid;
  final eDepth = edge.depth;
  final eObjId = edge.objectId;

  for (final otherId in candidateObjectIds) {
    final isSelf = otherId == eObjId;
    final depthEpsilon = isSelf ? 0.005 : 0.01;

    final otherMinD = objectMinDepth[otherId];
    if (otherMinD == null || otherMinD >= eDepth - depthEpsilon) {
      continue;
    }

    final otherRect = objectScreenBounds[otherId];
    if (otherRect == null || !otherRect.inflate(2.0).contains(mid)) {
      continue;
    }

    final faces = objectFaces[otherId];
    if (faces == null) continue;

    for (var fIdx = 0; fIdx < faces.length; fIdx++) {
      final face = faces[fIdx];
      if (face.minDepth >= eDepth - depthEpsilon) {
        continue;
      }
      if (!face.bounds.inflate(1.5).contains(mid)) {
        continue;
      }

      final a = face.pA;
      final b = face.pB;
      final c = face.pC;

      final det = (b.dx - a.dx) * (c.dy - a.dy) - (b.dy - a.dy) * (c.dx - a.dx);
      if (det.abs() < 1e-6) {
        continue;
      }
      final invDet = 1.0 / det;
      final px = mid.dx - a.dx;
      final py = mid.dy - a.dy;
      final wb = (px * (c.dy - a.dy) - py * (c.dx - a.dx)) * invDet;
      final wc = ((b.dx - a.dx) * py - (b.dy - a.dy) * px) * invDet;
      final wa = 1.0 - wb - wc;
      if (wa < -0.005 || wa > 1.005 || wb < -0.005 || wb > 1.005 || wc < -0.005 || wc > 1.005) {
        continue;
      }

      final faceDepthAtPoint = wa * face.zA + wb * face.zB + wc * face.zC;
      if (faceDepthAtPoint < eDepth - depthEpsilon) {
        return true;
      }
    }
  }
  return false;
}

