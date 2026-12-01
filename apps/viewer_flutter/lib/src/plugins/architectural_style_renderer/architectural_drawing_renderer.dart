import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

import '../../core/application/render_scene/render_scene_models.dart';
import '../../features/viewer/presentation/viewport/render_scene_viewport_projection.dart';
import '../../features/viewer/presentation/viewport/render_scene_viewport_types.dart';
import 'architectural_drawing_decorations.dart';
import 'architectural_drawing_shadows.dart';
import 'architectural_edge_extractor.dart';
import 'architectural_render_mode.dart';
import 'architectural_render_output.dart';
import 'architectural_shader_engine.dart';
import 'architectural_zbuffer_rasterizer.dart';

/// Standalone, pixel-accurate architectural & AI-ready Z-buffer renderer.
///
/// Produces crisp CAD drawings, blueprint schematics, clay plaster studies,
/// shaded renders, and pixel-aligned depth/normal/edge passes offscreen in a
/// background isolate so geometry is never distorted by painter's-algorithm
/// triangle sorting.
class ArchitecturalDrawingRenderer {
  const ArchitecturalDrawingRenderer({
    this.shaderEngine = const ArchitecturalShaderEngine(),
    this.edgeExtractor = const ArchitecturalEdgeExtractor(),
    this.decorations = const ArchitecturalDrawingDecorations(),
    this.shadows = const ArchitecturalDrawingShadows(),
  });

  final ArchitecturalShaderEngine shaderEngine;
  final ArchitecturalEdgeExtractor edgeExtractor;
  final ArchitecturalDrawingDecorations decorations;
  final ArchitecturalDrawingShadows shadows;

  /// Renders the 3D scene offscreen in a background isolate and returns the
  /// complete multi-pass [ArchitecturalRenderResult] (RGBA, depthMeters,
  /// normalized AI depth, world normals, CAD edge mask, and camera metadata).
  Future<ArchitecturalRenderResult> renderResult({
    required RenderScene scene,
    required RenderSceneCameraState camera,
    required ArchitecturalStyleOptions options,
    Size targetSize = const Size(1920, 1080),
    RenderSceneOrbitProjectionStyle orbitProjectionStyle =
        RenderSceneOrbitProjectionStyle.perspective,
    Set<String>? visibleKinds,
  }) {
    final input = _buildRasterizerInput(
      scene: scene,
      camera: camera,
      options: options,
      targetSize: targetSize,
      orbitProjectionStyle: orbitProjectionStyle,
      visibleKinds: visibleKinds,
    );
    return Isolate.run(() => ArchitecturalZBufferRasterizer.rasterize(input));
  }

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
    final result = await renderResult(
      scene: scene,
      camera: camera,
      options: options,
      targetSize: targetSize,
      orbitProjectionStyle: orbitProjectionStyle,
      visibleKinds: visibleKinds,
    );

    if (options.mode == ArchitecturalRenderMode.hiddenLine &&
        options.clayTone != ClayTone.blueprintCyan) {
      // Composite crisp paper border around the rasterized Z-buffer image.
      final descriptor = ui.ImageDescriptor.raw(
        await ui.ImmutableBuffer.fromUint8List(result.rgbaBytes),
        width: result.width,
        height: result.height,
        pixelFormat: ui.PixelFormat.rgba8888,
      );
      final codec = await descriptor.instantiateCodec();
      final frame = await codec.getNextFrame();
      final img = frame.image;
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      try {
        canvas.drawImage(img, Offset.zero, Paint());
        decorations.drawSubtlePaperBorder(
          canvas,
          Size(result.width.toDouble(), result.height.toDouble()),
        );
      } finally {
        img.dispose();
        codec.dispose();
        descriptor.dispose();
      }
      final picture = recorder.endRecording();
      final outImg = await picture.toImage(result.width, result.height);
      try {
        final byteData = await outImg.toByteData(format: ui.ImageByteFormat.png);
        if (byteData == null) {
          throw StateError('Failed to encode rendered image into PNG format.');
        }
        return byteData.buffer.asUint8List();
      } finally {
        outImg.dispose();
        picture.dispose();
      }
    }

    return result.toColorPngBytes();
  }

  /// Synchronous canvas painting entry point (uses the same Z-buffer engine).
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
    final input = _buildRasterizerInput(
      scene: scene,
      camera: camera,
      options: options,
      targetSize: targetSize,
      orbitProjectionStyle: orbitProjectionStyle,
      visibleKinds: visibleKinds,
    );
    final result = ArchitecturalZBufferRasterizer.rasterize(input);
    final w = result.width;
    final h = result.height;
    final rgba = result.rgbaBytes;
    final paint = Paint()..style = PaintingStyle.fill;

    // Emit horizontal RLE color spans onto the Canvas so synchronous tests
    // receive the exact Z-buffered output.
    for (var y = 0; y < h; y++) {
      final rowOff = y * w * 4;
      var x = 0;
      while (x < w) {
        final o = rowOff + x * 4;
        final r = rgba[o];
        final g = rgba[o + 1];
        final b = rgba[o + 2];
        final a = rgba[o + 3];
        var runEnd = x + 1;
        while (runEnd < w) {
          final no = rowOff + runEnd * 4;
          if (rgba[no] != r ||
              rgba[no + 1] != g ||
              rgba[no + 2] != b ||
              rgba[no + 3] != a) {
            break;
          }
          runEnd++;
        }
        paint.color = Color.fromARGB(a, r, g, b);
        canvas.drawRect(
          Rect.fromLTWH(x.toDouble(), y.toDouble(), (runEnd - x).toDouble(), 1.0),
          paint,
        );
        x = runEnd;
      }
    }

    if (options.mode == ArchitecturalRenderMode.hiddenLine &&
        options.clayTone != ClayTone.blueprintCyan) {
      decorations.drawSubtlePaperBorder(canvas, targetSize);
    }
  }

  RasterizerSceneInput _buildRasterizerInput({
    required RenderScene scene,
    required RenderSceneCameraState camera,
    required ArchitecturalStyleOptions options,
    required Size targetSize,
    required RenderSceneOrbitProjectionStyle orbitProjectionStyle,
    Set<String>? visibleKinds,
  }) {
    final width = targetSize.width.round().clamp(1, 8192);
    final height = targetSize.height.round().clamp(1, 8192);

    final isBlueprint = options.clayTone == ClayTone.blueprintCyan;
    final bgColor = isBlueprint
        ? const Color(0xFF0C2146)
        : options.resolvedBackgroundColor;

    final filteredObjects = scene.objects.where((object) {
      if (object.metadata['is_ground_plane'] == true) return false;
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
        material.id: decorations.parseMaterialColor(material.displayColor),
    };

    final basis = buildCameraBasis(
      center: camera.center,
      yawRadians: camera.yawRadians,
      pitchRadians: camera.pitchRadians,
      distance: camera.distance,
    );

    final lightVecRaw = options.normalizedLightVector;

    final opaquePosList = <double>[];
    final opaqueColorsList = <int>[];
    final opaqueObjIdsList = <int>[];
    final opaqueCasterList = <int>[];

    final glassPosList = <double>[];
    final glassColorsList = <int>[];

    final edgeSegList = <double>[];
    final edgeNormAList = <double>[];
    final edgeNormBList = <double>[];
    final edgeBoundaryList = <int>[];

    for (var objIdx = 0; objIdx < filteredObjects.length; objIdx++) {
      final object = filteredObjects[objIdx];
      final mesh = object.mesh;
      if (!mesh.hasGeometry) continue;

      final kind = object.kindKey;
      final isCaster = (kind == 'wall' || kind == 'roof') ? 1 : 0;
      final isWindow = kind == 'window';
      final isExplicitGlass = object.metadata['is_glass'] == true ||
          object.materialCategory.toLowerCase().contains('glass') ||
          object.materialCategory.toLowerCase().contains('shisha');
      final baseMaterialColor =
          materialColors[mesh.triangleMaterialIds.firstOrNull] ??
              decorations.fallbackObjectColor(kind);

      final triMatIds = mesh.triangleMaterialIds;
      final indices = mesh.indices;
      final positions = mesh.positions;

      for (var i = 0; i + 2 < indices.length; i += 3) {
        final ia = indices[i];
        final ib = indices[i + 1];
        final ic = indices[i + 2];
        if (ia < 0 ||
            ia >= positions.length ||
            ib < 0 ||
            ib >= positions.length ||
            ic < 0 ||
            ic >= positions.length) {
          continue;
        }
        final a = positions[ia];
        final b = positions[ib];
        final c = positions[ic];
        if (!a.x.isFinite ||
            !a.y.isFinite ||
            !a.z.isFinite ||
            !b.x.isFinite ||
            !b.y.isFinite ||
            !b.z.isFinite ||
            !c.x.isFinite ||
            !c.y.isFinite ||
            !c.z.isFinite) {
          continue;
        }

        final triIdx = i ~/ 3;
        final matId = triIdx < triMatIds.length ? triMatIds[triIdx] : null;
        final color = materialColors[matId] ?? baseMaterialColor;
        final isGlassTri =
            (isExplicitGlass && !isWindow) || (color.a < 0.96) || (isWindow && color.a < 0.99);

        if (isGlassTri) {
          glassPosList.addAll([a.x, a.y, a.z, b.x, b.y, b.z, c.x, c.y, c.z]);
          glassColorsList.add(color.toARGB32());
        } else {
          opaquePosList.addAll([a.x, a.y, a.z, b.x, b.y, b.z, c.x, c.y, c.z]);
          opaqueColorsList.add(color.toARGB32());
          opaqueObjIdsList.add(objIdx);
          opaqueCasterList.add(isCaster);
        }
      }

      if (options.edgeWidth > 0.01) {
        final edges = edgeExtractor.extractFromVertices(
          cacheKey: mesh,
          vertices: [
            for (final p in positions) StyleVector3D(p.x, p.y, p.z),
          ],
          indices: indices,
        );
        for (final edge in edges) {
          edgeSegList.addAll([
            edge.start.x,
            edge.start.y,
            edge.start.z,
            edge.end.x,
            edge.end.y,
            edge.end.z,
          ]);
          final na = edge.normalA;
          final nb = edge.normalB;
          if (na != null) {
            edgeNormAList.addAll([na.x, na.y, na.z]);
          } else {
            edgeNormAList.addAll([0.0, 0.0, 1.0]);
          }
          if (nb != null) {
            edgeNormBList.addAll([nb.x, nb.y, nb.z]);
          } else {
            edgeNormBList.addAll([0.0, 0.0, 1.0]);
          }
          edgeBoundaryList.add(edge.isBoundary || na == null || nb == null ? 1 : 0);
        }
      }
    }

    final modeIndex = switch (options.mode) {
      ArchitecturalRenderMode.clay => 0,
      ArchitecturalRenderMode.hiddenLine => 1,
      ArchitecturalRenderMode.shadedWithEdges => 2,
    };

    return RasterizerSceneInput(
      width: width,
      height: height,
      isPerspective: orbitProjectionStyle == RenderSceneOrbitProjectionStyle.perspective,
      fovDegrees: camera.fovDegrees,
      zoomScale: camera.zoomScale,
      cameraDistance: camera.distance,
      eyeX: basis.eye.x,
      eyeY: basis.eye.y,
      eyeZ: basis.eye.z,
      rightX: basis.right.x,
      rightY: basis.right.y,
      rightZ: basis.right.z,
      upX: basis.up.x,
      upY: basis.up.y,
      upZ: basis.up.z,
      fwdX: basis.forward.x,
      fwdY: basis.forward.y,
      fwdZ: basis.forward.z,
      boundsMinX: scene.bounds.min.x,
      boundsMinY: scene.bounds.min.y,
      boundsMinZ: scene.bounds.min.z,
      boundsMaxX: scene.bounds.max.x,
      boundsMaxY: scene.bounds.max.y,
      boundsMaxZ: scene.bounds.max.z,
      lightX: lightVecRaw[0],
      lightY: lightVecRaw[1],
      lightZ: lightVecRaw[2],
      bgArgb: bgColor.toARGB32(),
      edgeArgb: options.resolvedEdgeColor.toARGB32(),
      edgeWidthPx: options.edgeWidth * (height / 900.0).clamp(0.85, 2.5),
      sketchyEdges: options.sketchyEdges,
      modeIndex: modeIndex,
      clayBaseArgb: options.clayTone.baseSurfaceColor.toARGB32(),
      paperArgb: options.paperColor.toARGB32(),
      isBlueprint: isBlueprint,
      castShadows: options.castShadows,
      ambientIntensity: options.ambientLightIntensity,
      directionalIntensity: options.directionalLightIntensity,
      aoIntensity: options.ambientOcclusionIntensity,
      surfaceAlpha: options.surfaceAlpha,
      opaquePositions: Float32List.fromList(opaquePosList),
      opaqueColorsArgb: Int32List.fromList(opaqueColorsList),
      opaqueObjectIds: Int32List.fromList(opaqueObjIdsList),
      opaqueIsCaster: Uint8List.fromList(opaqueCasterList),
      glassPositions: Float32List.fromList(glassPosList),
      glassColorsArgb: Int32List.fromList(glassColorsList),
      edgeSegments: Float32List.fromList(edgeSegList),
      edgeNormalsA: Float32List.fromList(edgeNormAList),
      edgeNormalsB: Float32List.fromList(edgeNormBList),
      edgeIsBoundary: Uint8List.fromList(edgeBoundaryList),
      cameraMetadata: <String, Object?>{
        'projectionStyle': orbitProjectionStyle.name,
        'fovDegrees': camera.fovDegrees,
        'distance': camera.distance,
        'yawRadians': camera.yawRadians,
        'pitchRadians': camera.pitchRadians,
        'zoomScale': camera.zoomScale,
        'center': <double>[camera.center.x, camera.center.y, camera.center.z],
      },
    );
  }
}
