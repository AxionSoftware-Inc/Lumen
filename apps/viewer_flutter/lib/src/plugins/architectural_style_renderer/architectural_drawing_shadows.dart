import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../../core/application/render_scene/render_scene_models.dart';
import '../../features/viewer/presentation/viewport/render_scene_viewport_projection.dart';
import 'architectural_drawing_decorations.dart';
import 'architectural_edge_extractor.dart';
import 'architectural_render_mode.dart';
import 'architectural_shader_engine.dart';

class ArchitecturalDrawingShadows {
  const ArchitecturalDrawingShadows({
    this.decorations = const ArchitecturalDrawingDecorations(),
  });

  final ArchitecturalDrawingDecorations decorations;

  void drawGroundPlaneAndShadows({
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
        final customColor = customColorHex != null ? decorations.parseMaterialColor(customColorHex) : null;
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

    // 2. Draw ground cast shadow footprints for all non-ground objects
    final shadowPath = Path();

    for (final obj in filteredObjects) {
      if (obj.elementId == 999999 ||
          obj.kindKey == 'site' ||
          obj.metadata['is_ground_plane'] == true) {
        continue;
      }
      final b = obj.bounds;
      if (!b.isFinite) continue;

      final zTop = b.max.z;
      final dz = zTop - zGround;
      if (dz <= 0.02) continue;

      final shiftX = -lx * (dz / lz);
      final shiftY = -ly * (dz / lz);

      // Footprint projected to ground
      final c0 = RenderScenePoint(x: b.min.x, y: b.min.y, z: zGround);
      final c1 = RenderScenePoint(x: b.max.x, y: b.min.y, z: zGround);
      final c2 = RenderScenePoint(x: b.max.x, y: b.max.y, z: zGround);
      final c3 = RenderScenePoint(x: b.min.x, y: b.max.y, z: zGround);

      // Top projected shadow corners
      final s0 = RenderScenePoint(x: b.min.x + shiftX, y: b.min.y + shiftY, z: zGround);
      final s1 = RenderScenePoint(x: b.max.x + shiftX, y: b.min.y + shiftY, z: zGround);
      final s2 = RenderScenePoint(x: b.max.x + shiftX, y: b.max.y + shiftY, z: zGround);
      final s3 = RenderScenePoint(x: b.min.x + shiftX, y: b.max.y + shiftY, z: zGround);

      final pts3D = [c0, c1, c2, c3, s0, s1, s2, s3];
      final pts2D = <Offset>[];
      for (final p in pts3D) {
        final prj = projection.project(p);
        if (prj.depth > 0.05) pts2D.add(prj.screen);
      }

      if (pts2D.length >= 3) {
        // Compute 2D convex hull of projected footprint points
        pts2D.sort((a, b) => a.dx != b.dx ? a.dx.compareTo(b.dx) : a.dy.compareTo(b.dy));
        final lower = <Offset>[];
        for (final p in pts2D) {
          while (lower.length >= 2) {
            final a = lower[lower.length - 2];
            final b = lower[lower.length - 1];
            if ((b.dx - a.dx) * (p.dy - a.dy) - (b.dy - a.dy) * (p.dx - a.dx) <= 0) {
              lower.removeLast();
            } else {
              break;
            }
          }
          lower.add(p);
        }
        final upper = <Offset>[];
        for (var i = pts2D.length - 1; i >= 0; i--) {
          final p = pts2D[i];
          while (upper.length >= 2) {
            final a = upper[upper.length - 2];
            final b = upper[upper.length - 1];
            if ((b.dx - a.dx) * (p.dy - a.dy) - (b.dy - a.dy) * (p.dx - a.dx) <= 0) {
              upper.removeLast();
            } else {
              break;
            }
          }
          upper.add(p);
        }
        lower.removeLast();
        upper.removeLast();
        final hull = [...lower, ...upper];

        if (hull.length >= 3) {
          final polyPath = Path()..moveTo(hull[0].dx, hull[0].dy);
          for (var i = 1; i < hull.length; i++) {
            polyPath.lineTo(hull[i].dx, hull[i].dy);
          }
          polyPath.close();
          shadowPath.addPath(polyPath, Offset.zero);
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

  bool isPointInCastShadow(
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

      if (rayIntersectsAABB(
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

  bool rayIntersectsAABB({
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
