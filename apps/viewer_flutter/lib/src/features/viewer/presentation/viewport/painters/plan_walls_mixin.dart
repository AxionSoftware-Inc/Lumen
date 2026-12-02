import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../../core/application/render_scene/render_scene_models.dart';
import '../render_scene_viewport_projection.dart';
import '../render_scene_viewport_types.dart';
import '../../../../../plugins/object_pattern_style/object_pattern_style_plugin.dart';
import 'plan_scene_mixin.dart';
import 'viewport_painter_models.dart';

mixin PlanWallsMixin on PlanSceneMixin {
  void drawPlanWallFootprints(
    Canvas canvas,
    RenderSceneProjection projection,
    Iterable<RenderSceneObject> objects,
  ) {
    final footprints = <PlanWallFootprint>[];
    final wallPolygons = <List<Offset>>[];
    for (final wall in objects) {
      if (wall.kindKey != 'wall') continue;
      if (selectedLevelId != null &&
          wall.levelId != null &&
          wall.levelId != selectedLevelId) {
        continue;
      }
      final geom = resolveWallPlanGeometry(wall);
      if (geom == null || geom.corners.isEmpty) continue;

      final screen = geom.corners
          .map((point) => projection.project(point).screen)
          .toList(growable: false);
      if (screen.isEmpty) continue;
      if (screen.length >= 3) {
        wallPolygons.add(screen);
      }

      final id = wall.elementId?.toString();
      final selected = id != null && selectedElementIds.contains(id);
      final highlighted = id != null && id == highlightedElementId;
      final path = Path()..moveTo(screen.first.dx, screen.first.dy);
      for (final point in screen.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }
      path.close();
      footprints.add(
        PlanWallFootprint(
          path: path,
          geometry: geom,
          selected: selected,
          highlighted: highlighted,
          elementId: id,
          wall: wall,
        ),
      );
    }
    if (footprints.isEmpty) return;

    // A floor plan is one horizontal cut through the wall network, not a
    // stack of independent wall rectangles. Unioning the cut footprints
    // removes doubled outlines, square end caps and protruding corners at
    // miter, tee and cross joins while preserving the semantic wall objects
    // used for picking and editing.
    final joinedWallPath = _unionPaths(
      footprints.map((footprint) => footprint.path),
    );

    // Revit-style 2D floor plan directional extruded shadow volume:
    // Sweeps every wall footprint along the sun vector into one unified layer
    // so shadows stay seamlessly attached to walls without floating gaps or seams.
    if (shadowsEnabled &&
        displayStyle != RenderSceneDisplayStyle.wireframe &&
        wallPolygons.isNotEmpty) {
      final zoom = projection.planCamera.zoom;
      final azRad = settings.sunAzimuthDegrees * math.pi / 180.0;
      final altRad = settings.sunAltitudeDegrees * math.pi / 180.0;
      final cotAlt = (math.cos(altRad) / math.max(math.sin(altRad), 0.15))
          .clamp(0.25, 2.2);
      final shadowDist = (zoom * 0.65 * cotAlt).clamp(6.0, 42.0);
      final sDelta = Offset(math.cos(azRad) * shadowDist, math.sin(azRad) * shadowDist);
      final alpha = (settings.shadowIntensity * 135).round().clamp(26, 115);

      final extrudedShadow = Path();
      for (final poly in wallPolygons) {
        appendExtrudedPlanShadow(extrudedShadow, poly, sDelta);
      }
      drawUniformPlanShadow(canvas, extrudedShadow, alpha);

      // Solid background underlay prevents shadow from darkening wall interior.
      canvas.drawPath(
        joinedWallPath,
        Paint()
          ..style = PaintingStyle.fill
          ..color = const Color(0xFFFFFFFF),
      );
    }

    const wallColor = Color(0xFF334155);
    const outlineColor = Color(0xFF0F172A);
    final wallFill = displayStyle == RenderSceneDisplayStyle.solid
        ? wallColor
        : const Color(0xFFE2E8F0).withValues(alpha: 0.85);
    canvas.drawPath(
      joinedWallPath,
      Paint()
        ..style = PaintingStyle.fill
        ..color = wallFill,
    );

    if (settings.wallCutPattern == 'diagonal') {
      canvas.save();
      canvas.clipPath(joinedWallPath);
      drawHatchPattern(
        canvas,
        joinedWallPath,
        joinedWallPath.getBounds(),
        1,
        outlineColor.withValues(alpha: 0.35),
      );
      canvas.restore();
    }

    // Render individual wall custom styles (material color and hatch patterns)
    for (final footprint in footprints) {
      var style = effectiveStyleRegistry?.getEffectiveStyle(
        elementId: footprint.elementId,
        kindKey: 'wall',
      );
      if (style == null || (!style.hasPattern && style.fillColor == null)) {
        final patternName = footprint.wall?.metadata['pattern_type']?.toString();
        if (patternName != null && patternName.isNotEmpty) {
          final patternType = ArchitecturalPatternType.values.where(
            (p) => p.name.toLowerCase() == patternName.toLowerCase(),
          ).firstOrNull;
          if (patternType != null && patternType != ArchitecturalPatternType.none) {
            final colorHex = footprint.wall?.metadata['material_color']?.toString();
            Color? matColor;
            if (colorHex != null && colorHex.startsWith('#')) {
              final hex = colorHex.replaceAll('#', '');
              final val = int.tryParse(hex, radix: 16);
              if (val != null) matColor = Color(hex.length <= 6 ? (0xFF000000 | val) : val);
            }
            style = ObjectPatternStyle(
              fillColor: matColor,
              patternType: patternType,
            );
          }
        }
      }
      if (style != null && (style.fillColor != null || style.hasPattern)) {
        final wallMin = footprint.wall?.bounds.min;
        final anchor = wallMin != null
            ? projection.project(RenderScenePoint(x: wallMin.x, y: wallMin.y, z: 0.0)).screen
            : footprint.path.getBounds().topLeft;
        const ArchitecturalPatternRasterizer().drawStyledSurface(
          canvas: canvas,
          path: footprint.path,
          style: style,
          zoomFactor: (projection.planCamera.zoom / 40.0).clamp(0.3, 4.0),
          anchor: anchor,
        );
      }
    }

    // Keep assembly geometry semantic and lightweight. Layer strips from
    // touching walls are unioned before paint, so their hatches continue
    // through corners instead of drawing a rectangular cap for every wall.
    // Skip expensive multi-pass layer hatch fills unless zoomed in close enough (> 16px screen thickness)
    final zoom = projection.planCamera.zoom;
    if (settings.wallCutPattern == 'layers' && footprints.length <= 1500) {
      final layerBands = <PlanLayerBandKey, List<Path>>{};
      for (final footprint in footprints) {
        if (footprint.elementId != null &&
            ((effectiveStyleRegistry?.hasCustomStyle(footprint.elementId!) ?? false) ||
                footprint.wall?.metadata['pattern_type'] != null)) {
          continue; // Don't overwrite the custom material pattern with default layer hatch
        }
        final geom = footprint.geometry;
        if (geom.curved || geom.layerBands.length <= 1) continue;
        if (geom.thickness * zoom < 16.0) continue;

        for (final band in geom.layerBands) {
          final pts = band.$2;
          final p0 = projection.project(pts[0]).screen;
          final p1 = projection.project(pts[1]).screen;
          final p2 = projection.project(pts[2]).screen;
          final p3 = projection.project(pts[3]).screen;
          final layerPath = Path()
            ..moveTo(p0.dx, p0.dy)
            ..lineTo(p1.dx, p1.dy)
            ..lineTo(p2.dx, p2.dy)
            ..lineTo(p3.dx, p3.dy)
            ..close();
          layerBands.putIfAbsent(band.$1, () => <Path>[]).add(layerPath);
        }
      }

      if (layerBands.isNotEmpty) {
        final orderedBands = layerBands.entries.toList(growable: false)
          ..sort((a, b) => a.key.layerIndex.compareTo(b.key.layerIndex));
        for (final entry in orderedBands) {
          final bandPath = _unionPaths(entry.value);
          final layerColor =
              materialColorForId(entry.key.materialId) ?? wallColor;
          canvas.save();
          canvas.clipPath(joinedWallPath);
          canvas.drawPath(
            bandPath,
            Paint()
              ..style = PaintingStyle.fill
              ..color = layerColor.withValues(alpha: 0.34),
          );
          drawHatchPattern(
            canvas,
            bandPath,
            bandPath.getBounds(),
            entry.key.layerIndex,
            layerColor.withValues(alpha: 0.34),
          );
          canvas.drawPath(
            bandPath,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 0.85
              ..strokeJoin = StrokeJoin.miter
              ..color = wallColor.withValues(alpha: 0.55),
          );
          canvas.restore();
        }
      }
    }

    // In Revit-style architectural floor plans, joined walls of the same network
    // form a continuous, seamless solid with clean outer and inner contours.
    // We intentionally do not draw cut-off side lines or artificial junction seam
    // lines across joined corners and T-intersections, allowing joinedWallPath to
    // render as one unified, monolithic architectural cut.

    // The network gets exactly one architectural cut outline. Selection is a
    // separate transient overlay and never reintroduces per-wall normal
    // outlines at unselected joins.
    canvas.drawPath(
      joinedWallPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = settings.thinLines ? 1.0 : 1.6
        ..strokeJoin = StrokeJoin.miter
        ..color = outlineColor,
    );
    for (final footprint in footprints) {
      if (!footprint.selected && !footprint.highlighted) continue;
      final color = footprint.selected
          ? const Color(0xFF2563EB)
          : const Color(0xFFDC2626);
      canvas.drawPath(
        footprint.path,
        Paint()
          ..style = PaintingStyle.fill
          ..color = color.withValues(alpha: 0.22),
      );
      canvas.drawPath(
        footprint.path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..strokeJoin = StrokeJoin.miter
          ..color = color,
      );
    }
  }


  Path _unionPaths(Iterable<Path> paths) {
    final iterator = paths.iterator;
    if (!iterator.moveNext()) return Path();
    var result = iterator.current;
    while (iterator.moveNext()) {
      try {
        result = Path.combine(PathOperation.union, result, iterator.current);
      } catch (_) {
        result.addPath(iterator.current, Offset.zero);
      }
    }
    return result;
  }
}
