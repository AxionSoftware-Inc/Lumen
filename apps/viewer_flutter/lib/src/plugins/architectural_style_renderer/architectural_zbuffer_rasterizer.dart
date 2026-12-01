import 'dart:math' as math;
import 'dart:typed_data';

import 'architectural_render_output.dart';

/// Pure-Dart input packet for isolate-safe Z-buffer rasterization.
class RasterizerSceneInput {
  const RasterizerSceneInput({
    required this.width,
    required this.height,
    required this.isPerspective,
    required this.fovDegrees,
    required this.zoomScale,
    required this.cameraDistance,
    required this.eyeX,
    required this.eyeY,
    required this.eyeZ,
    required this.rightX,
    required this.rightY,
    required this.rightZ,
    required this.upX,
    required this.upY,
    required this.upZ,
    required this.fwdX,
    required this.fwdY,
    required this.fwdZ,
    required this.boundsMinX,
    required this.boundsMinY,
    required this.boundsMinZ,
    required this.boundsMaxX,
    required this.boundsMaxY,
    required this.boundsMaxZ,
    required this.lightX,
    required this.lightY,
    required this.lightZ,
    required this.bgArgb,
    required this.edgeArgb,
    required this.edgeWidthPx,
    this.sketchyEdges = false,
    required this.modeIndex,
    required this.clayBaseArgb,
    required this.paperArgb,
    required this.isBlueprint,
    required this.castShadows,
    required this.ambientIntensity,
    required this.directionalIntensity,
    required this.aoIntensity,
    required this.surfaceAlpha,
    required this.opaquePositions,
    required this.opaqueColorsArgb,
    required this.opaqueObjectIds,
    required this.opaqueIsCaster,
    required this.glassPositions,
    required this.glassColorsArgb,
    required this.edgeSegments,
    required this.edgeNormalsA,
    required this.edgeNormalsB,
    required this.edgeIsBoundary,
    required this.cameraMetadata,
  });

  final int width;
  final int height;
  final bool isPerspective;
  final double fovDegrees;
  final double zoomScale;
  final double cameraDistance;
  final double eyeX, eyeY, eyeZ;
  final double rightX, rightY, rightZ;
  final double upX, upY, upZ;
  final double fwdX, fwdY, fwdZ;
  final double boundsMinX, boundsMinY, boundsMinZ;
  final double boundsMaxX, boundsMaxY, boundsMaxZ;
  final double lightX, lightY, lightZ;
  final int bgArgb;
  final int edgeArgb;
  final double edgeWidthPx;
  final bool sketchyEdges;
  final int modeIndex;
  final int clayBaseArgb;
  final int paperArgb;
  final bool isBlueprint;
  final bool castShadows;
  final double ambientIntensity;
  final double directionalIntensity;
  final double aoIntensity;
  final double surfaceAlpha;

  /// Flat XYZ triples per triangle (9 floats per triangle).
  final Float32List opaquePositions;
  final Int32List opaqueColorsArgb;
  final Int32List opaqueObjectIds;
  final Uint8List opaqueIsCaster;

  /// Flat XYZ triples per glass triangle (9 floats per triangle).
  final Float32List glassPositions;
  final Int32List glassColorsArgb;

  /// Flat start/end XYZ pairs (6 floats per edge).
  final Float32List edgeSegments;
  final Float32List edgeNormalsA;
  final Float32List edgeNormalsB;
  final Uint8List edgeIsBoundary;

  final Map<String, Object?> cameraMetadata;
}

/// High-precision software Z-buffer + Shadow Map + CAD Edge rasterizer.
///
/// Produces pixel-accurate geometry with zero painter's-algorithm overlap
/// artifacts, perspective-correct depth interpolation, shadow mapping, and
/// AI-ready depth/normal/edge passes.
class ArchitecturalZBufferRasterizer {
  const ArchitecturalZBufferRasterizer();

  static const double _nearPlane = 0.15;

  static ArchitecturalRenderResult rasterize(RasterizerSceneInput input) {
    final w = input.width;
    final h = input.height;
    final pixelCount = w * h;

    final rgba = Uint8List(pixelCount * 4);
    final depthMeters = Float32List(pixelCount);
    final normalBytes = Uint8List(pixelCount * 3);
    final edgeMask = Uint8List(pixelCount);
    final objectIds = Int32List(pixelCount);

    // Initialize buffers
    final bgR = (input.bgArgb >> 16) & 0xFF;
    final bgG = (input.bgArgb >> 8) & 0xFF;
    final bgB = input.bgArgb & 0xFF;
    final bgA = (input.bgArgb >> 24) & 0xFF;

    for (var i = 0; i < pixelCount; i++) {
      depthMeters[i] = double.infinity;
      objectIds[i] = -1;
      final o = i * 4;
      rgba[o] = bgR;
      rgba[o + 1] = bgG;
      rgba[o + 2] = bgB;
      rgba[o + 3] = bgA;
      final n = i * 3;
      normalBytes[n] = 128;
      normalBytes[n + 1] = 128;
      normalBytes[n + 2] = 255;
    }

    // Blueprint grid background (if blueprint mode)
    if (input.isBlueprint) {
      _drawBlueprintGridPixels(rgba, w, h);
    }

    // Projection constants matching RenderSceneProjection
    final fovClamped = input.fovDegrees.clamp(20.0, 120.0);
    final halfFovRad = (fovClamped * 0.5) * math.pi / 180.0;
    final fovFactor = 1.0 / (2.0 * math.tan(halfFovRad));
    final focalDistance = math.max(input.cameraDistance, 1.0);
    final orthoScale = (input.zoomScale * fovFactor) / focalDistance;
    final screenScale = math.max(h.toDouble(), 1.0);
    final halfW = w * 0.5;
    final halfH = h * 0.5;

    // 1. Optional Directional Shadow Map (512x512)
    const shadowSize = 512;
    Float32List? shadowMap;
    double sCenterX = 0, sCenterY = 0, sCenterZ = 0;
    double sRightX = 1, sRightY = 0, sRightZ = 0;
    double sUpX = 0, sUpY = 1, sUpZ = 0;
    double sLightX = 0, sLightY = 0, sLightZ = 1;
    double sHalfExtent = 10.0;

    if (input.castShadows && input.opaquePositions.isNotEmpty) {
      shadowMap = Float32List(shadowSize * shadowSize);
      for (var i = 0; i < shadowMap.length; i++) {
        shadowMap[i] = double.infinity;
      }
      sCenterX = (input.boundsMinX + input.boundsMaxX) * 0.5;
      sCenterY = (input.boundsMinY + input.boundsMaxY) * 0.5;
      sCenterZ = (input.boundsMinZ + input.boundsMaxZ) * 0.5;
      final spanX = input.boundsMaxX - input.boundsMinX;
      final spanY = input.boundsMaxY - input.boundsMinY;
      final spanZ = input.boundsMaxZ - input.boundsMinZ;
      sHalfExtent = math.max(math.sqrt(spanX * spanX + spanY * spanY + spanZ * spanZ) * 0.55, 2.0);

      // Light basis (light rays travel in -lightDir, camera looks along -lightDir)
      final lLen = math.sqrt(
        input.lightX * input.lightX + input.lightY * input.lightY + input.lightZ * input.lightZ,
      );
      sLightX = lLen > 1e-6 ? input.lightX / lLen : 0.4;
      sLightY = lLen > 1e-6 ? input.lightY / lLen : -0.5;
      sLightZ = lLen > 1e-6 ? input.lightZ / lLen : 0.75;

      // Choose up vector not parallel to sLight
      final upRefX = sLightZ.abs() > 0.95 ? 0.0 : 0.0;
      final upRefY = sLightZ.abs() > 0.95 ? 1.0 : 0.0;
      final upRefZ = sLightZ.abs() > 0.95 ? 0.0 : 1.0;

      // right = upRef x sLight
      var rx = upRefY * sLightZ - upRefZ * sLightY;
      var ry = upRefZ * sLightX - upRefX * sLightZ;
      var rz = upRefX * sLightY - upRefY * sLightX;
      final rLen = math.sqrt(rx * rx + ry * ry + rz * rz).clamp(1e-6, double.infinity);
      sRightX = rx / rLen;
      sRightY = ry / rLen;
      sRightZ = rz / rLen;

      // up = sLight x right
      sUpX = sLightY * sRightZ - sLightZ * sRightY;
      sUpY = sLightZ * sRightX - sLightX * sRightZ;
      sUpZ = sLightX * sRightY - sLightY * sRightX;

      _buildShadowMap(
        shadowMap: shadowMap,
        size: shadowSize,
        positions: input.opaquePositions,
        isCaster: input.opaqueIsCaster,
        cx: sCenterX,
        cy: sCenterY,
        cz: sCenterZ,
        rx: sRightX,
        ry: sRightY,
        rz: sRightZ,
        ux: sUpX,
        uy: sUpY,
        uz: sUpZ,
        lx: sLightX,
        ly: sLightY,
        lz: sLightZ,
        halfExtent: sHalfExtent,
      );
    }

    // 2. Opaque Triangle Rasterization Pass
    final triCount = input.opaquePositions.length ~/ 9;
    final clippedBuf = Float64List(18);

    for (var t = 0; t < triCount; t++) {
      final pOff = t * 9;
      final ax = input.opaquePositions[pOff];
      final ay = input.opaquePositions[pOff + 1];
      final az = input.opaquePositions[pOff + 2];
      final bx = input.opaquePositions[pOff + 3];
      final by = input.opaquePositions[pOff + 4];
      final bz = input.opaquePositions[pOff + 5];
      final cx = input.opaquePositions[pOff + 6];
      final cy = input.opaquePositions[pOff + 7];
      final cz = input.opaquePositions[pOff + 8];

      // Geometric normal
      final e1x = bx - ax, e1y = by - ay, e1z = bz - az;
      final e2x = cx - ax, e2y = cy - ay, e2z = cz - az;
      var nx = e1y * e2z - e1z * e2y;
      var ny = e1z * e2x - e1x * e2z;
      var nz = e1x * e2y - e1y * e2x;
      final nLen = math.sqrt(nx * nx + ny * ny + nz * nz);
      if (nLen <= 1e-8) continue;
      nx /= nLen;
      ny /= nLen;
      nz /= nLen;

      // Double-sided orientation: flip normal toward camera so inverted BIM
      // windings never disappear or shade upside down.
      final midX = (ax + bx + cx) / 3.0;
      final midY = (ay + by + cy) / 3.0;
      final midZ = (az + bz + cz) / 3.0;
      final toEyeX = input.isPerspective ? (input.eyeX - midX) : -input.fwdX;
      final toEyeY = input.isPerspective ? (input.eyeY - midY) : -input.fwdY;
      final toEyeZ = input.isPerspective ? (input.eyeZ - midZ) : -input.fwdZ;
      if (nx * toEyeX + ny * toEyeY + nz * toEyeZ < 0.0) {
        nx = -nx;
        ny = -ny;
        nz = -nz;
      }

      final objId = input.opaqueObjectIds[t];
      final origColor = input.opaqueColorsArgb[t];

      // Near-plane clip in perspective mode
      final subCount = _clipTriangleToNear(
        ax, ay, az, bx, by, bz, cx, cy, cz,
        input,
        clippedBuf,
      );

      final nByteX = (128 + nx * 127.0).round().clamp(0, 255);
      final nByteY = (128 + ny * 127.0).round().clamp(0, 255);
      final nByteZ = (128 + nz * 127.0).round().clamp(0, 255);

      for (var s = 0; s < subCount; s++) {
        final sOff = s * 9;
        final v0x = clippedBuf[sOff];
        final v0y = clippedBuf[sOff + 1];
        final v0z = clippedBuf[sOff + 2];
        final v1x = clippedBuf[sOff + 3];
        final v1y = clippedBuf[sOff + 4];
        final v1z = clippedBuf[sOff + 5];
        final v2x = clippedBuf[sOff + 6];
        final v2y = clippedBuf[sOff + 7];
        final v2z = clippedBuf[sOff + 8];

        _rasterizeOpaqueTriangle(
          v0x, v0y, v0z,
          v1x, v1y, v1z,
          v2x, v2y, v2z,
          nx, ny, nz,
          nByteX, nByteY, nByteZ,
          origColor,
          objId,
          input,
          w, h,
          fovFactor, orthoScale, screenScale, halfW, halfH,
          rgba, depthMeters, normalBytes, objectIds,
          shadowMap, shadowSize,
          sCenterX, sCenterY, sCenterZ,
          sRightX, sRightY, sRightZ,
          sUpX, sUpY, sUpZ,
          sLightX, sLightY, sLightZ,
          sHalfExtent,
        );
      }
    }

    // 3. Screen-Space Crease & Contact AO (depth/normal discontinuity)
    if (input.aoIntensity > 0.01 && input.modeIndex != 1 /* hiddenLine */) {
      _applyScreenSpaceCreaseAo(rgba, depthMeters, objectIds, w, h, input.aoIntensity);
    }

    // 4. Glass Transparency Pass (depth-tested against opaque Z-buffer)
    final glassCount = input.glassPositions.length ~/ 9;
    for (var g = 0; g < glassCount; g++) {
      final pOff = g * 9;
      final ax = input.glassPositions[pOff];
      final ay = input.glassPositions[pOff + 1];
      final az = input.glassPositions[pOff + 2];
      final bx = input.glassPositions[pOff + 3];
      final by = input.glassPositions[pOff + 4];
      final bz = input.glassPositions[pOff + 5];
      final cx = input.glassPositions[pOff + 6];
      final cy = input.glassPositions[pOff + 7];
      final cz = input.glassPositions[pOff + 8];

      final subCount = _clipTriangleToNear(ax, ay, az, bx, by, bz, cx, cy, cz, input, clippedBuf);
      final glassArgb = input.glassColorsArgb[g];
      for (var s = 0; s < subCount; s++) {
        final sOff = s * 9;
        _rasterizeGlassTriangle(
          clippedBuf[sOff], clippedBuf[sOff + 1], clippedBuf[sOff + 2],
          clippedBuf[sOff + 3], clippedBuf[sOff + 4], clippedBuf[sOff + 5],
          clippedBuf[sOff + 6], clippedBuf[sOff + 7], clippedBuf[sOff + 8],
          glassArgb,
          input,
          w, h,
          fovFactor, orthoScale, screenScale, halfW, halfH,
          rgba, depthMeters,
        );
      }
    }

    // 5. Crisp Z-Tested CAD Edges
    if (input.edgeWidthPx > 0.01) {
      final edgeCount = input.edgeSegments.length ~/ 6;
      final edgeR = (input.edgeArgb >> 16) & 0xFF;
      final edgeG = (input.edgeArgb >> 8) & 0xFF;
      final edgeB = input.edgeArgb & 0xFF;
      final edgeA = ((input.edgeArgb >> 24) & 0xFF) / 255.0;
      final radius = (input.edgeWidthPx * 0.5).clamp(0.45, 2.5);

      for (var e = 0; e < edgeCount; e++) {
        final sOff = e * 6;
        final ax = input.edgeSegments[sOff];
        final ay = input.edgeSegments[sOff + 1];
        final az = input.edgeSegments[sOff + 2];
        final bx = input.edgeSegments[sOff + 3];
        final by = input.edgeSegments[sOff + 4];
        final bz = input.edgeSegments[sOff + 5];

        // Check silhouette/crease visibility if normals exist
        final nOff = e * 3;
        final isBoundary = input.edgeIsBoundary[e] == 1;
        if (!isBoundary) {
          final nax = input.edgeNormalsA[nOff];
          final nay = input.edgeNormalsA[nOff + 1];
          final naz = input.edgeNormalsA[nOff + 2];
          final nbx = input.edgeNormalsB[nOff];
          final nby = input.edgeNormalsB[nOff + 1];
          final nbz = input.edgeNormalsB[nOff + 2];
          final dotNorm = nax * nbx + nay * nby + naz * nbz;
          // Sharp corner (< ~145 deg -> dot < 0.82) OR silhouette edge
          if (dotNorm > 0.82) {
            final mx = (ax + bx) * 0.5;
            final my = (ay + by) * 0.5;
            final mz = (az + bz) * 0.5;
            final vx = input.isPerspective ? (input.eyeX - mx) : -input.fwdX;
            final vy = input.isPerspective ? (input.eyeY - my) : -input.fwdY;
            final vz = input.isPerspective ? (input.eyeZ - mz) : -input.fwdZ;
            final dA = nax * vx + nay * vy + naz * vz;
            final dB = nbx * vx + nby * vy + nbz * vz;
            if ((dA >= 0 && dB >= 0) || (dA <= 0 && dB <= 0)) {
              continue;
            }
          }
        }

        _rasterizeZTestedLine(
          ax, ay, az, bx, by, bz,
          input,
          w, h,
          fovFactor, orthoScale, screenScale, halfW, halfH,
          depthMeters, rgba, edgeMask,
          edgeR, edgeG, edgeB, edgeA,
          radius,
        );
      }
    }

    // 6. Compute AI-ready Normalized 8-bit Depth Map
    final normalizedDepth = Uint8List(pixelCount);
    var minD = double.infinity;
    var maxD = 0.0;
    for (var i = 0; i < pixelCount; i++) {
      final d = depthMeters[i];
      if (d.isFinite) {
        if (d < minD) minD = d;
        if (d > maxD) maxD = d;
      }
    }
    final range = (maxD - minD).clamp(0.01, double.infinity);
    if (minD.isFinite) {
      for (var i = 0; i < pixelCount; i++) {
        final d = depthMeters[i];
        if (!d.isFinite) {
          normalizedDepth[i] = 0;
        } else {
          final norm = 1.0 - ((d - minD) / range).clamp(0.0, 1.0);
          // Reserve 0 for sky/background; map geometry to 24..255
          normalizedDepth[i] = (24.0 + norm * 231.0).round().clamp(1, 255);
        }
      }
    }

    final metadata = Map<String, Object?>.from(input.cameraMetadata);
    metadata['nearDepthMeters'] = minD.isFinite ? minD : 0.0;
    metadata['farDepthMeters'] = maxD;
    metadata['width'] = w;
    metadata['height'] = h;

    return ArchitecturalRenderResult(
      width: w,
      height: h,
      rgbaBytes: rgba,
      depthMeters: depthMeters,
      normalizedDepthBytes: normalizedDepth,
      normalBytes: normalBytes,
      edgeMaskBytes: edgeMask,
      cameraMetadata: metadata,
    );
  }

  static void _drawBlueprintGridPixels(Uint8List rgba, int w, int h) {
    for (var y = 0; y < h; y++) {
      final isMajorY = y % 120 == 0;
      final isMinorY = !isMajorY && y % 30 == 0;
      if (!isMajorY && !isMinorY) continue;
      final alpha = isMajorY ? 0.16 : 0.06;
      for (var x = 0; x < w; x++) {
        final o = (y * w + x) * 4;
        rgba[o] = (rgba[o] * (1 - alpha) + 147 * alpha).round().clamp(0, 255);
        rgba[o + 1] = (rgba[o + 1] * (1 - alpha) + 197 * alpha).round().clamp(0, 255);
        rgba[o + 2] = (rgba[o + 2] * (1 - alpha) + 253 * alpha).round().clamp(0, 255);
      }
    }
    for (var x = 0; x < w; x++) {
      final isMajorX = x % 120 == 0;
      final isMinorX = !isMajorX && x % 30 == 0;
      if (!isMajorX && !isMinorX) continue;
      final alpha = isMajorX ? 0.16 : 0.06;
      for (var y = 0; y < h; y++) {
        final o = (y * w + x) * 4;
        rgba[o] = (rgba[o] * (1 - alpha) + 147 * alpha).round().clamp(0, 255);
        rgba[o + 1] = (rgba[o + 1] * (1 - alpha) + 197 * alpha).round().clamp(0, 255);
        rgba[o + 2] = (rgba[o + 2] * (1 - alpha) + 253 * alpha).round().clamp(0, 255);
      }
    }
  }

  static int _clipTriangleToNear(
    double ax, double ay, double az,
    double bx, double by, double bz,
    double cx, double cy, double cz,
    RasterizerSceneInput input,
    Float64List outBuf,
  ) {
    if (!input.isPerspective) {
      outBuf[0] = ax; outBuf[1] = ay; outBuf[2] = az;
      outBuf[3] = bx; outBuf[4] = by; outBuf[5] = bz;
      outBuf[6] = cx; outBuf[7] = cy; outBuf[8] = cz;
      return 1;
    }

    final da = (ax - input.eyeX) * input.fwdX + (ay - input.eyeY) * input.fwdY + (az - input.eyeZ) * input.fwdZ;
    final db = (bx - input.eyeX) * input.fwdX + (by - input.eyeY) * input.fwdY + (bz - input.eyeZ) * input.fwdZ;
    final dc = (cx - input.eyeX) * input.fwdX + (cy - input.eyeY) * input.fwdY + (cz - input.eyeZ) * input.fwdZ;

    final in0 = da >= _nearPlane;
    final in1 = db >= _nearPlane;
    final in2 = dc >= _nearPlane;
    final count = (in0 ? 1 : 0) + (in1 ? 1 : 0) + (in2 ? 1 : 0);

    if (count == 3) {
      outBuf[0] = ax; outBuf[1] = ay; outBuf[2] = az;
      outBuf[3] = bx; outBuf[4] = by; outBuf[5] = bz;
      outBuf[6] = cx; outBuf[7] = cy; outBuf[8] = cz;
      return 1;
    }
    if (count == 0) return 0;

    if (count == 1) {
      double vx, vy, vz, dv, o1x, o1y, o1z, do1, o2x, o2y, o2z, do2;
      if (in0) {
        vx = ax; vy = ay; vz = az; dv = da;
        o1x = bx; o1y = by; o1z = bz; do1 = db;
        o2x = cx; o2y = cy; o2z = cz; do2 = dc;
      } else if (in1) {
        vx = bx; vy = by; vz = bz; dv = db;
        o1x = ax; o1y = ay; o1z = az; do1 = da;
        o2x = cx; o2y = cy; o2z = cz; do2 = dc;
      } else {
        vx = cx; vy = cy; vz = cz; dv = dc;
        o1x = ax; o1y = ay; o1z = az; do1 = da;
        o2x = bx; o2y = by; o2z = bz; do2 = db;
      }
      final t1 = (do1 - dv).abs() > 1e-9 ? ((_nearPlane - dv) / (do1 - dv)).clamp(0.0, 1.0) : 0.0;
      final t2 = (do2 - dv).abs() > 1e-9 ? ((_nearPlane - dv) / (do2 - dv)).clamp(0.0, 1.0) : 0.0;
      outBuf[0] = vx; outBuf[1] = vy; outBuf[2] = vz;
      outBuf[3] = vx + (o1x - vx) * t1; outBuf[4] = vy + (o1y - vy) * t1; outBuf[5] = vz + (o1z - vz) * t1;
      outBuf[6] = vx + (o2x - vx) * t2; outBuf[7] = vy + (o2y - vy) * t2; outBuf[8] = vz + (o2z - vz) * t2;
      return 1;
    }

    // count == 2
    double i1x, i1y, i1z, d1, i2x, i2y, i2z, d2, vox, voy, voz, dOut;
    if (!in0) {
      vox = ax; voy = ay; voz = az; dOut = da;
      i1x = bx; i1y = by; i1z = bz; d1 = db;
      i2x = cx; i2y = cy; i2z = cz; d2 = dc;
    } else if (!in1) {
      vox = bx; voy = by; voz = bz; dOut = db;
      i1x = ax; i1y = ay; i1z = az; d1 = da;
      i2x = cx; i2y = cy; i2z = cz; d2 = dc;
    } else {
      vox = cx; voy = cy; voz = cz; dOut = dc;
      i1x = ax; i1y = ay; i1z = az; d1 = da;
      i2x = bx; i2y = by; i2z = bz; d2 = db;
    }
    final t1 = (dOut - d1).abs() > 1e-9 ? ((_nearPlane - d1) / (dOut - d1)).clamp(0.0, 1.0) : 0.0;
    final t2 = (dOut - d2).abs() > 1e-9 ? ((_nearPlane - d2) / (dOut - d2)).clamp(0.0, 1.0) : 0.0;
    final m1x = i1x + (vox - i1x) * t1, m1y = i1y + (voy - i1y) * t1, m1z = i1z + (voz - i1z) * t1;
    final m2x = i2x + (vox - i2x) * t2, m2y = i2y + (voy - i2y) * t2, m2z = i2z + (voz - i2z) * t2;

    outBuf[0] = i1x; outBuf[1] = i1y; outBuf[2] = i1z;
    outBuf[3] = i2x; outBuf[4] = i2y; outBuf[5] = i2z;
    outBuf[6] = m2x; outBuf[7] = m2y; outBuf[8] = m2z;

    outBuf[9] = i1x; outBuf[10] = i1y; outBuf[11] = i1z;
    outBuf[12] = m2x; outBuf[13] = m2y; outBuf[14] = m2z;
    outBuf[15] = m1x; outBuf[16] = m1y; outBuf[17] = m1z;
    return 2;
  }

  static void _projectPoint(
    double px, double py, double pz,
    RasterizerSceneInput input,
    double fovFactor, double orthoScale, double screenScale, double halfW, double halfH,
    Float64List out3,
  ) {
    final dx = px - input.eyeX;
    final dy = py - input.eyeY;
    final dz = pz - input.eyeZ;
    final camX = dx * input.rightX + dy * input.rightY + dz * input.rightZ;
    final camY = dx * input.upX + dy * input.upY + dz * input.upZ;
    final depth = dx * input.fwdX + dy * input.fwdY + dz * input.fwdZ;
    final scale = input.isPerspective
        ? (input.zoomScale * fovFactor) / math.max(_nearPlane, depth)
        : orthoScale;
    out3[0] = halfW + (camX * scale) * screenScale;
    out3[1] = halfH - (camY * scale) * screenScale;
    out3[2] = depth;
  }

  static void _buildShadowMap({
    required Float32List shadowMap,
    required int size,
    required Float32List positions,
    required Uint8List isCaster,
    required double cx, required double cy, required double cz,
    required double rx, required double ry, required double rz,
    required double ux, required double uy, required double uz,
    required double lx, required double ly, required double lz,
    required double halfExtent,
  }) {
    final triCount = positions.length ~/ 9;
    final invScale = (size * 0.5) / halfExtent;
    final halfS = size * 0.5;

    for (var t = 0; t < triCount; t++) {
      if (isCaster[t] == 0) continue;
      final o = t * 9;
      final ax = positions[o] - cx, ay = positions[o + 1] - cy, az = positions[o + 2] - cz;
      final bx = positions[o + 3] - cx, by = positions[o + 4] - cy, bz = positions[o + 5] - cz;
      final dcx = positions[o + 6] - cx, dcy = positions[o + 7] - cy, dcz = positions[o + 8] - cz;

      final x0 = (ax * rx + ay * ry + az * rz) * invScale + halfS;
      final y0 = (ax * ux + ay * uy + az * uz) * invScale + halfS;
      final z0 = ax * lx + ay * ly + az * lz;

      final x1 = (bx * rx + by * ry + bz * rz) * invScale + halfS;
      final y1 = (bx * ux + by * uy + bz * uz) * invScale + halfS;
      final z1 = bx * lx + by * ly + bz * lz;

      final x2 = (dcx * rx + dcy * ry + dcz * rz) * invScale + halfS;
      final y2 = (dcx * ux + dcy * uy + dcz * uz) * invScale + halfS;
      final z2 = dcx * lx + dcy * ly + dcz * lz;

      final area = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0);
      if (area.abs() < 0.05) continue;
      final invArea = 1.0 / area;

      final minX = math.max(0, math.min(x0, math.min(x1, x2)).floor());
      final maxX = math.min(size - 1, math.max(x0, math.max(x1, x2)).ceil());
      final minY = math.max(0, math.min(y0, math.min(y1, y2)).floor());
      final maxY = math.min(size - 1, math.max(y0, math.max(y1, y2)).ceil());

      for (var py = minY; py <= maxY; py++) {
        final sy = py + 0.5;
        final row = py * size;
        for (var px = minX; px <= maxX; px++) {
          final sx = px + 0.5;
          final w0 = ((x1 - sx) * (y2 - sy) - (y1 - sy) * (x2 - sx)) * invArea;
          final w1 = ((x2 - sx) * (y0 - sy) - (y2 - sy) * (x0 - sx)) * invArea;
          final w2 = 1.0 - w0 - w1;
          if (w0 < 0 || w1 < 0 || w2 < 0) continue;
          // Higher z along lightDir = closer to sun! Store negative so smaller = closer.
          final depthVal = -(w0 * z0 + w1 * z1 + w2 * z2);
          final idx = row + px;
          if (depthVal < shadowMap[idx]) {
            shadowMap[idx] = depthVal;
          }
        }
      }
    }
  }

  static void _rasterizeOpaqueTriangle(
    double ax, double ay, double az,
    double bx, double by, double bz,
    double cx, double cy, double cz,
    double nx, double ny, double nz,
    int nByteX, int nByteY, int nByteZ,
    int origColorArgb,
    int objId,
    RasterizerSceneInput input,
    int w, int h,
    double fovFactor, double orthoScale, double screenScale, double halfW, double halfH,
    Uint8List rgba,
    Float32List depthMeters,
    Uint8List normalBytes,
    Int32List objectIds,
    Float32List? shadowMap,
    int shadowSize,
    double sCenterX, double sCenterY, double sCenterZ,
    double sRightX, double sRightY, double sRightZ,
    double sUpX, double sUpY, double sUpZ,
    double sLightX, double sLightY, double sLightZ,
    double sHalfExtent,
  ) {
    final p0 = Float64List(3);
    final p1 = Float64List(3);
    final p2 = Float64List(3);
    _projectPoint(ax, ay, az, input, fovFactor, orthoScale, screenScale, halfW, halfH, p0);
    _projectPoint(bx, by, bz, input, fovFactor, orthoScale, screenScale, halfW, halfH, p1);
    _projectPoint(cx, cy, cz, input, fovFactor, orthoScale, screenScale, halfW, halfH, p2);

    var x0 = p0[0], y0 = p0[1], z0 = p0[2];
    var x1 = p1[0], y1 = p1[1], z1 = p1[2];
    var x2 = p2[0], y2 = p2[1], z2 = p2[2];

    var area = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0);
    if (area.abs() < 0.05) return;

    // Ensure positive winding
    var v0x = ax, v0y = ay, v0z = az;
    var v1x = bx, v1y = by, v1z = bz;
    var v2x = cx, v2y = cy, v2z = cz;
    if (area < 0) {
      area = -area;
      var tx = x1; x1 = x2; x2 = tx;
      var ty = y1; y1 = y2; y2 = ty;
      var tz = z1; z1 = z2; z2 = tz;
      tx = v1x; v1x = v2x; v2x = tx;
      ty = v1y; v1y = v2y; v2y = ty;
      tz = v1z; v1z = v2z; v2z = tz;
    }

    final minX = math.max(0, math.min(x0, math.min(x1, x2)).floor());
    final maxX = math.min(w - 1, math.max(x0, math.max(x1, x2)).ceil());
    final minY = math.max(0, math.min(y0, math.min(y1, y2)).floor());
    final maxY = math.min(h - 1, math.max(y0, math.max(y1, y2)).ceil());
    if (minX > maxX || minY > maxY) return;

    final invArea = 1.0 / area;
    final invZ0 = input.isPerspective ? 1.0 / math.max(_nearPlane, z0) : 1.0;
    final invZ1 = input.isPerspective ? 1.0 / math.max(_nearPlane, z1) : 1.0;
    final invZ2 = input.isPerspective ? 1.0 / math.max(_nearPlane, z2) : 1.0;

    // Precompute lit/unlit colors for this triangle normal
    final dotLight = nx * input.lightX + ny * input.lightY + nz * input.lightZ;
    final diffuse = dotLight > 0.0 ? dotLight : 0.0;
    final skyFactor = ((nz + 1.0) * 0.5).clamp(0.0, 1.0);
    final cavityOcclusion = nz < -0.1 ? 0.45 : 0.0;
    final aoFactor = (1.0 - cavityOcclusion * input.aoIntensity).clamp(0.25, 1.0);

    final litColor = _shadeTriangleColor(
      modeIndex: input.modeIndex,
      origArgb: origColorArgb,
      clayBaseArgb: input.clayBaseArgb,
      paperArgb: input.paperArgb,
      isBlueprint: input.isBlueprint,
      diffuse: diffuse,
      skyFactor: skyFactor,
      aoFactor: aoFactor,
      ambient: input.ambientIntensity,
      directional: input.directionalIntensity,
      inShadow: false,
    );
    final shadowedColor = shadowMap != null && diffuse > 0.001
        ? _shadeTriangleColor(
            modeIndex: input.modeIndex,
            origArgb: origColorArgb,
            clayBaseArgb: input.clayBaseArgb,
            paperArgb: input.paperArgb,
            isBlueprint: input.isBlueprint,
            diffuse: 0.0,
            skyFactor: skyFactor,
            aoFactor: aoFactor,
            ambient: input.ambientIntensity,
            directional: input.directionalIntensity,
            inShadow: true,
          )
        : litColor;

    final litR = (litColor >> 16) & 0xFF;
    final litG = (litColor >> 8) & 0xFF;
    final litB = litColor & 0xFF;
    final shR = (shadowedColor >> 16) & 0xFF;
    final shG = (shadowedColor >> 8) & 0xFF;
    final shB = shadowedColor & 0xFF;

    final sInvScale = shadowMap != null ? (shadowSize * 0.5) / sHalfExtent : 0.0;
    final sHalf = shadowSize * 0.5;
    final bias = 0.08 + (1.0 - dotLight.abs()) * 0.14;

    for (var py = minY; py <= maxY; py++) {
      final sy = py + 0.5;
      final row = py * w;
      for (var px = minX; px <= maxX; px++) {
        final sx = px + 0.5;
        final w0 = ((x1 - sx) * (y2 - sy) - (y1 - sy) * (x2 - sx)) * invArea;
        final w1 = ((x2 - sx) * (y0 - sy) - (y2 - sy) * (x0 - sx)) * invArea;
        final w2 = 1.0 - w0 - w1;
        if (w0 < -1e-4 || w1 < -1e-4 || w2 < -1e-4) continue;

        final double pixelDepth;
        final double u0, u1, u2;
        if (input.isPerspective) {
          final invZ = w0 * invZ0 + w1 * invZ1 + w2 * invZ2;
          if (invZ <= 1e-6) continue;
          pixelDepth = 1.0 / invZ;
          u0 = (w0 * invZ0) * pixelDepth;
          u1 = (w1 * invZ1) * pixelDepth;
          u2 = (w2 * invZ2) * pixelDepth;
        } else {
          pixelDepth = w0 * z0 + w1 * z1 + w2 * z2;
          u0 = w0;
          u1 = w1;
          u2 = w2;
        }

        final idx = row + px;
        if (pixelDepth >= depthMeters[idx]) continue;

        depthMeters[idx] = pixelDepth;
        objectIds[idx] = objId;

        final nOff = idx * 3;
        normalBytes[nOff] = nByteX;
        normalBytes[nOff + 1] = nByteY;
        normalBytes[nOff + 2] = nByteZ;

        var shadowFactor = 0.0;
        if (shadowMap != null && diffuse > 0.001) {
          final wx = (u0 * v0x + u1 * v1x + u2 * v2x) - sCenterX;
          final wy = (u0 * v0y + u1 * v1y + u2 * v2y) - sCenterY;
          final wz = (u0 * v0z + u1 * v1z + u2 * v2z) - sCenterZ;
          final smX = (wx * sRightX + wy * sRightY + wz * sRightZ) * sInvScale + sHalf;
          final smY = (wx * sUpX + wy * sUpY + wz * sUpZ) * sInvScale + sHalf;
          final smZ = -(wx * sLightX + wy * sLightY + wz * sLightZ);
          final ix = smX.floor();
          final iy = smY.floor();
          if (ix >= 1 && ix < shadowSize - 1 && iy >= 1 && iy < shadowSize - 1) {
            // 2x2 PCF soft shadow
            var hits = 0;
            if (smZ - bias > shadowMap[iy * shadowSize + ix]) hits++;
            if (smZ - bias > shadowMap[iy * shadowSize + ix + 1]) hits++;
            if (smZ - bias > shadowMap[(iy + 1) * shadowSize + ix]) hits++;
            if (smZ - bias > shadowMap[(iy + 1) * shadowSize + ix + 1]) hits++;
            shadowFactor = hits * 0.25;
          }
        }

        final o = idx * 4;
        if (shadowFactor <= 0.0) {
          rgba[o] = litR;
          rgba[o + 1] = litG;
          rgba[o + 2] = litB;
        } else if (shadowFactor >= 1.0) {
          rgba[o] = shR;
          rgba[o + 1] = shG;
          rgba[o + 2] = shB;
        } else {
          final invS = 1.0 - shadowFactor;
          rgba[o] = (litR * invS + shR * shadowFactor).round();
          rgba[o + 1] = (litG * invS + shG * shadowFactor).round();
          rgba[o + 2] = (litB * invS + shB * shadowFactor).round();
        }
        rgba[o + 3] = 255;
      }
    }
  }

  static void _rasterizeGlassTriangle(
    double ax, double ay, double az,
    double bx, double by, double bz,
    double cx, double cy, double cz,
    int glassArgb,
    RasterizerSceneInput input,
    int w, int h,
    double fovFactor, double orthoScale, double screenScale, double halfW, double halfH,
    Uint8List rgba,
    Float32List depthMeters,
  ) {
    final p0 = Float64List(3);
    final p1 = Float64List(3);
    final p2 = Float64List(3);
    _projectPoint(ax, ay, az, input, fovFactor, orthoScale, screenScale, halfW, halfH, p0);
    _projectPoint(bx, by, bz, input, fovFactor, orthoScale, screenScale, halfW, halfH, p1);
    _projectPoint(cx, cy, cz, input, fovFactor, orthoScale, screenScale, halfW, halfH, p2);

    var x0 = p0[0], y0 = p0[1], z0 = p0[2];
    var x1 = p1[0], y1 = p1[1], z1 = p1[2];
    var x2 = p2[0], y2 = p2[1], z2 = p2[2];

    var area = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0);
    if (area.abs() < 0.05) return;
    if (area < 0) {
      area = -area;
      final tx = x1; x1 = x2; x2 = tx;
      final ty = y1; y1 = y2; y2 = ty;
      final tz = z1; z1 = z2; z2 = tz;
    }

    final minX = math.max(0, math.min(x0, math.min(x1, x2)).floor());
    final maxX = math.min(w - 1, math.max(x0, math.max(x1, x2)).ceil());
    final minY = math.max(0, math.min(y0, math.min(y1, y2)).floor());
    final maxY = math.min(h - 1, math.max(y0, math.max(y1, y2)).ceil());
    if (minX > maxX || minY > maxY) return;

    final invArea = 1.0 / area;
    final invZ0 = input.isPerspective ? 1.0 / math.max(_nearPlane, z0) : 1.0;
    final invZ1 = input.isPerspective ? 1.0 / math.max(_nearPlane, z1) : 1.0;
    final invZ2 = input.isPerspective ? 1.0 / math.max(_nearPlane, z2) : 1.0;

    final gr = (glassArgb >> 16) & 0xFF;
    final gg = (glassArgb >> 8) & 0xFF;
    final gb = glassArgb & 0xFF;
    final ga = (((glassArgb >> 24) & 0xFF) / 255.0).clamp(0.15, 0.55);
    final invA = 1.0 - ga;

    for (var py = minY; py <= maxY; py++) {
      final sy = py + 0.5;
      final row = py * w;
      for (var px = minX; px <= maxX; px++) {
        final sx = px + 0.5;
        final w0 = ((x1 - sx) * (y2 - sy) - (y1 - sy) * (x2 - sx)) * invArea;
        final w1 = ((x2 - sx) * (y0 - sy) - (y2 - sy) * (x0 - sx)) * invArea;
        final w2 = 1.0 - w0 - w1;
        if (w0 < 0 || w1 < 0 || w2 < 0) continue;

        final double pixelDepth;
        if (input.isPerspective) {
          final invZ = w0 * invZ0 + w1 * invZ1 + w2 * invZ2;
          if (invZ <= 1e-6) continue;
          pixelDepth = 1.0 / invZ;
        } else {
          pixelDepth = w0 * z0 + w1 * z1 + w2 * z2;
        }

        final idx = row + px;
        if (pixelDepth >= depthMeters[idx]) continue;

        final o = idx * 4;
        rgba[o] = (rgba[o] * invA + gr * ga).round().clamp(0, 255);
        rgba[o + 1] = (rgba[o + 1] * invA + gg * ga).round().clamp(0, 255);
        rgba[o + 2] = (rgba[o + 2] * invA + gb * ga).round().clamp(0, 255);
      }
    }
  }

  static void _applyScreenSpaceCreaseAo(
    Uint8List rgba,
    Float32List depthMeters,
    Int32List objectIds,
    int w,
    int h,
    double aoIntensity,
  ) {
    final strength = (aoIntensity * 0.28).clamp(0.05, 0.25);
    for (var y = 1; y < h - 1; y++) {
      final row = y * w;
      for (var x = 1; x < w - 1; x++) {
        final idx = row + x;
        final d = depthMeters[idx];
        if (!d.isFinite) continue;
        final oid = objectIds[idx];
        var occ = 0;
        if (objectIds[idx - 1] != oid && depthMeters[idx - 1] < d - 0.03) occ++;
        if (objectIds[idx + 1] != oid && depthMeters[idx + 1] < d - 0.03) occ++;
        if (objectIds[idx - w] != oid && depthMeters[idx - w] < d - 0.03) occ++;
        if (objectIds[idx + w] != oid && depthMeters[idx + w] < d - 0.03) occ++;
        if (occ > 0) {
          final factor = 1.0 - strength * (occ * 0.25);
          final o = idx * 4;
          rgba[o] = (rgba[o] * factor).round();
          rgba[o + 1] = (rgba[o + 1] * factor).round();
          rgba[o + 2] = (rgba[o + 2] * factor).round();
        }
      }
    }
  }

  static void _rasterizeZTestedLine(
    double ax, double ay, double az,
    double bx, double by, double bz,
    RasterizerSceneInput input,
    int w, int h,
    double fovFactor, double orthoScale, double screenScale, double halfW, double halfH,
    Float32List depthMeters,
    Uint8List rgba,
    Uint8List edgeMask,
    int er, int eg, int eb, double ea,
    double radius,
  ) {
    var x0 = ax, y0 = ay, z0 = az;
    var x1 = bx, y1 = by, z1 = bz;

    if (input.isPerspective) {
      final da = (x0 - input.eyeX) * input.fwdX + (y0 - input.eyeY) * input.fwdY + (z0 - input.eyeZ) * input.fwdZ;
      final db = (x1 - input.eyeX) * input.fwdX + (y1 - input.eyeY) * input.fwdY + (z1 - input.eyeZ) * input.fwdZ;
      if (da < _nearPlane && db < _nearPlane) return;
      if (da < _nearPlane) {
        final t = ((_nearPlane - da) / (db - da)).clamp(0.0, 1.0);
        x0 = x0 + (x1 - x0) * t;
        y0 = y0 + (y1 - y0) * t;
        z0 = z0 + (z1 - z0) * t;
      } else if (db < _nearPlane) {
        final t = ((_nearPlane - db) / (da - db)).clamp(0.0, 1.0);
        x1 = x1 + (x0 - x1) * t;
        y1 = y1 + (y0 - y1) * t;
        z1 = z1 + (z0 - z1) * t;
      }
    }

    final p0 = Float64List(3);
    final p1 = Float64List(3);
    _projectPoint(x0, y0, z0, input, fovFactor, orthoScale, screenScale, halfW, halfH, p0);
    _projectPoint(x1, y1, z1, input, fovFactor, orthoScale, screenScale, halfW, halfH, p1);

    final sx0 = p0[0], sy0 = p0[1], d0 = p0[2];
    final sx1 = p1[0], sy1 = p1[1], d1 = p1[2];

    var startX = sx0, startY = sy0;
    var endX = sx1, endY = sy1;
    var dx = endX - startX;
    var dy = endY - startY;
    final rawLen = math.sqrt(dx * dx + dy * dy);
    if (input.sketchyEdges && rawLen > 6.0) {
      final h1 = ((math.sin(ax * 12.9898 + ay * 78.233 + az * 37.719) * 43758.5453) % 1.0).abs() - 0.5;
      final h2 = ((math.sin(bx * 39.346 + by * 11.135 + bz * 83.155) * 43758.5453) % 1.0).abs() - 0.5;
      final dirX = dx / rawLen;
      final dirY = dy / rawLen;
      final perpX = -dirY;
      final perpY = dirX;
      final overshoot = rawLen > 18.0 ? 3.5 * input.edgeWidthPx : 0.0;
      startX += -dirX * overshoot * h1.abs() + perpX * (h1 * 2.2);
      startY += -dirY * overshoot * h1.abs() + perpY * (h1 * 2.2);
      endX += dirX * overshoot * h2.abs() + perpX * (h2 * 2.2);
      endY += dirY * overshoot * h2.abs() + perpY * (h2 * 2.2);
      dx = endX - startX;
      dy = endY - startY;
    }

    final steps = math.max(dx.abs(), dy.abs()).ceil();
    if (steps <= 0 || steps > 16384) return;

    final invZ0 = input.isPerspective ? 1.0 / math.max(_nearPlane, d0) : 1.0;
    final invZ1 = input.isPerspective ? 1.0 / math.max(_nearPlane, d1) : 1.0;
    final rCeil = radius.ceil();

    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      var fx = startX + dx * t;
      var fy = startY + dy * t;
      if (input.sketchyEdges && rawLen > 12.0) {
        final wobble = math.sin(t * math.pi * 3.0 + ax + by) * 0.65;
        fx += (-dy / rawLen) * wobble;
        fy += (dx / rawLen) * wobble;
      }
      final px = fx.round();
      final py = fy.round();
      if (px < -rCeil || px >= w + rCeil || py < -rCeil || py >= h + rCeil) continue;

      final lineDepth = input.isPerspective
          ? 1.0 / (invZ0 + (invZ1 - invZ0) * t)
          : (d0 + (d1 - d0) * t);

      for (var oy = -rCeil; oy <= rCeil; oy++) {
        final yy = py + oy;
        if (yy < 0 || yy >= h) continue;
        final row = yy * w;
        for (var ox = -rCeil; ox <= rCeil; ox++) {
          final xx = px + ox;
          if (xx < 0 || xx >= w) continue;
          final dist = math.sqrt((xx - fx) * (xx - fx) + (yy - fy) * (yy - fy));
          if (dist > radius + 0.5) continue;

          final idx = row + xx;
          final bufD = depthMeters[idx];
          if (bufD.isFinite && lineDepth > bufD * 1.008 + 0.04) continue;

          final coverage = ((radius + 0.5 - dist).clamp(0.0, 1.0)) * ea;
          if (coverage <= 0.02) continue;
          final invC = 1.0 - coverage;
          final o = idx * 4;
          rgba[o] = (rgba[o] * invC + er * coverage).round().clamp(0, 255);
          rgba[o + 1] = (rgba[o + 1] * invC + eg * coverage).round().clamp(0, 255);
          rgba[o + 2] = (rgba[o + 2] * invC + eb * coverage).round().clamp(0, 255);
          rgba[o + 3] = 255;

          final maskVal = (coverage * 255.0).round().clamp(0, 255);
          if (maskVal > edgeMask[idx]) edgeMask[idx] = maskVal;
        }
      }
    }
  }

  static int _shadeTriangleColor({
    required int modeIndex,
    required int origArgb,
    required int clayBaseArgb,
    required int paperArgb,
    required bool isBlueprint,
    required double diffuse,
    required double skyFactor,
    required double aoFactor,
    required double ambient,
    required double directional,
    required bool inShadow,
  }) {
    if (modeIndex == 1) {
      // Hidden Line / Blueprint
      if (isBlueprint) {
        final shade = inShadow ? 0.72 : (0.85 + diffuse * 0.15);
        final r = (0x1E * shade).round().clamp(0, 255);
        final g = (0x3A * shade).round().clamp(0, 255);
        final b = (0x8A * shade).round().clamp(0, 255);
        return (0xFF << 24) | (r << 16) | (g << 8) | b;
      }
      final shade = inShadow ? 0.88 : (0.94 + diffuse * 0.06);
      final pr = ((paperArgb >> 16) & 0xFF) * shade;
      final pg = ((paperArgb >> 8) & 0xFF) * shade;
      final pb = (paperArgb & 0xFF) * shade;
      return (0xFF << 24) |
          (pr.round().clamp(0, 255) << 16) |
          (pg.round().clamp(0, 255) << 8) |
          pb.round().clamp(0, 255);
    }

    final baseArgb = modeIndex == 0 ? clayBaseArgb : origArgb;
    final br = (baseArgb >> 16) & 0xFF;
    final bg = (baseArgb >> 8) & 0xFF;
    final bb = baseArgb & 0xFF;

    final sun = inShadow ? 0.0 : (directional * diffuse);
    final amb = ambient * (0.78 + 0.22 * skyFactor);
    final rawLight = (amb + sun) * aoFactor;

    final light = modeIndex == 0
        ? (inShadow ? (rawLight * 0.88).clamp(0.36, 0.62) : rawLight.clamp(0.55, 1.08))
        : (inShadow ? (rawLight * 0.82).clamp(0.45, 0.72) : rawLight.clamp(0.68, 1.12));

    final r = (br * light).round().clamp(0, 255);
    final g = (bg * light).round().clamp(0, 255);
    final b = (bb * light).round().clamp(0, 255);
    return (0xFF << 24) | (r << 16) | (g << 8) | b;
  }
}
