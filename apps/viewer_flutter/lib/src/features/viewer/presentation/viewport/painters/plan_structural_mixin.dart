import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../elements/application/element_parameter_values.dart';
import '../../../../elements/application/parameters/linear_element_parameters.dart';
import '../render_scene_viewport_projection.dart';
import '../render_scene_viewport_types.dart';
import 'plan_scene_mixin.dart';
import 'viewport_painter_models.dart';

/// 2D floor plan painter for structural columns and beams.
mixin PlanStructuralMixin on PlanSceneMixin {
  bool _hasFamilySymbolMetadata(RenderSceneObject object) {
    final svg = (object.metadata['family_plan_svg'] ??
            object.metadata['property.family_plan_svg'])
        ?.toString()
        .trim();
    if (svg != null && svg.isNotEmpty) return true;
    final assetId = (object.metadata['family_asset_id'] ??
            object.metadata['property.family_asset_id'] ??
            object.metadata['asset_id'])
        ?.toString()
        .trim();
    return assetId != null && assetId.isNotEmpty;
  }

  void drawPlanStructuralElements(
    Canvas canvas,
    RenderSceneProjection projection,
    Iterable<RenderSceneObject> objects,
  ) {
    final movingId = draftObjectMove?.object.elementId;
    final visibleBounds = (Offset.zero & projection.canvasSize).inflate(48.0);
    final columns = <RenderSceneObject>[];
    final beams = <RenderSceneObject>[];

    for (final object in objects) {
      if (object.elementId == movingId) continue;
      if (selectedLevelId != null &&
          object.levelId != null &&
          object.levelId != selectedLevelId) {
        continue;
      }
      if (object.kindKey == 'beam') {
        beams.add(object);
      } else if (object.kindKey == 'column' &&
          !_hasFamilySymbolMetadata(object)) {
        columns.add(object);
      }
    }

    if (beams.isNotEmpty) {
      _drawPlanBeams(canvas, projection, beams, visibleBounds);
    }
    if (columns.isNotEmpty) {
      _drawPlanColumns(canvas, projection, columns, visibleBounds);
    }
  }

  void _drawPlanBeams(
    Canvas canvas,
    RenderSceneProjection projection,
    List<RenderSceneObject> beams,
    Rect visibleBounds,
  ) {
    final isWireframe = displayStyle == RenderSceneDisplayStyle.wireframe;
    final fillPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = const Color(0xFF94A3B8).withValues(alpha: 0.16);
    final edgePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.35
      ..color = const Color(0xFF475569);
    final centerPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = const Color(0xFF1D4ED8).withValues(alpha: 0.65);

    for (final beam in beams) {
      final params = LinearElementParameters.fromObject(beam);
      final sx = params.startX;
      final sy = params.startY;
      final ex = params.endX;
      final ey = params.endY;
      final width = params.widthMeters ?? 0.30;
      if (sx == null || sy == null || ex == null || ey == null) continue;

      final dx = ex - sx;
      final dy = ey - sy;
      final len = math.sqrt(dx * dx + dy * dy);
      if (len <= 1e-4) continue;
      final ux = dx / len;
      final uy = dy / len;
      final startCut = params.startCutbackMeters.clamp(0.0, len * 0.45);
      final endCut = params.endCutbackMeters.clamp(0.0, len * 0.45);
      if (startCut + endCut >= len - 0.02) continue;

      final ax = sx + ux * startCut;
      final ay = sy + uy * startCut;
      final bx = ex - ux * endCut;
      final by = ey - uy * endCut;
      final halfW = width * 0.5;
      final nx = -uy * halfW;
      final ny = ux * halfW;
      final z = beam.bounds.max.z;

      final p0 = projection
          .project(RenderScenePoint(x: ax + nx, y: ay + ny, z: z))
          .screen;
      final p1 = projection
          .project(RenderScenePoint(x: bx + nx, y: by + ny, z: z))
          .screen;
      final p2 = projection
          .project(RenderScenePoint(x: bx - nx, y: by - ny, z: z))
          .screen;
      final p3 = projection
          .project(RenderScenePoint(x: ax - nx, y: ay - ny, z: z))
          .screen;

      final rectBounds = Path()
        ..moveTo(p0.dx, p0.dy)
        ..lineTo(p1.dx, p1.dy)
        ..lineTo(p2.dx, p2.dy)
        ..lineTo(p3.dx, p3.dy)
        ..close();
      if (!visibleBounds.overlaps(rectBounds.getBounds())) continue;

      if (!isWireframe) {
        canvas.drawPath(rectBounds, fillPaint);
      }
      _drawDashedSegment(canvas, p0, p1, edgePaint);
      _drawDashedSegment(canvas, p3, p2, edgePaint);
      canvas.drawLine(p0, p3, edgePaint);
      canvas.drawLine(p1, p2, edgePaint);

      final cStart =
          projection.project(RenderScenePoint(x: ax, y: ay, z: z)).screen;
      final cEnd =
          projection.project(RenderScenePoint(x: bx, y: by, z: z)).screen;
      _drawCenterlineSegment(canvas, cStart, cEnd, centerPaint);
    }
  }

  void _drawPlanColumns(
    Canvas canvas,
    RenderSceneProjection projection,
    List<RenderSceneObject> columns,
    Rect visibleBounds,
  ) {
    final isSolid = displayStyle == RenderSceneDisplayStyle.solid;
    final isWireframe = displayStyle == RenderSceneDisplayStyle.wireframe;
    final zoom = projection.planCamera.zoom;

    final azRad = settings.sunAzimuthDegrees * math.pi / 180.0;
    final altRad = settings.sunAltitudeDegrees * math.pi / 180.0;
    final cotAlt = (math.cos(altRad) / math.max(math.sin(altRad), 0.25))
        .clamp(0.35, 1.65);
    final shadowDist = zoom * 0.90 * cotAlt;
    final sDelta = Offset(
      math.cos(azRad) * shadowDist,
      math.sin(azRad) * shadowDist,
    );
    final alpha = (settings.shadowIntensity * 115).round().clamp(32, 96);

    final columnPolygons = <List<Offset>>[];
    final columnPaths = <Path>[];

    for (final column in columns) {
      final cx = elementParameterDouble(column, 'position_x') ??
          column.bounds.center.x;
      final cy = elementParameterDouble(column, 'position_y') ??
          column.bounds.center.y;
      final width = elementParameterDouble(column, 'width_meters') ??
          math.max(column.bounds.width, 0.20);
      final depth = elementParameterDouble(column, 'depth_meters') ??
          math.max(column.bounds.depth, 0.20);
      final hw = width * 0.5;
      final hd = depth * 0.5;
      final z = column.bounds.min.z;

      final pts = <Offset>[
        projection
            .project(RenderScenePoint(x: cx - hw, y: cy - hd, z: z))
            .screen,
        projection
            .project(RenderScenePoint(x: cx + hw, y: cy - hd, z: z))
            .screen,
        projection
            .project(RenderScenePoint(x: cx + hw, y: cy + hd, z: z))
            .screen,
        projection
            .project(RenderScenePoint(x: cx - hw, y: cy + hd, z: z))
            .screen,
      ];

      final path = Path()
        ..moveTo(pts[0].dx, pts[0].dy)
        ..lineTo(pts[1].dx, pts[1].dy)
        ..lineTo(pts[2].dx, pts[2].dy)
        ..lineTo(pts[3].dx, pts[3].dy)
        ..close();

      if (!visibleBounds.overlaps(path.getBounds())) continue;
      columnPolygons.add(pts);
      columnPaths.add(path);
    }

    if (columnPaths.isEmpty) return;

    if (shadowsEnabled && !isWireframe) {
      final extruded = Path();
      final cutout = Path();
      for (var i = 0; i < columnPolygons.length; i++) {
        appendExtrudedPlanShadow(extruded, columnPolygons[i], sDelta);
        cutout.addPath(columnPaths[i], Offset.zero);
      }
      drawUniformPlanShadow(canvas, extruded, alpha, cutoutPath: cutout);
    }

    final fillPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = isSolid
          ? const Color(0xFF1E293B)
          : const Color(0xFF334155).withValues(alpha: 0.85);
    final outlinePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.65
      ..color = const Color(0xFF0F172A);
    final crossPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = Colors.white.withValues(alpha: 0.35);

    for (var i = 0; i < columnPaths.length; i++) {
      final path = columnPaths[i];
      final pts = columnPolygons[i];
      if (!isWireframe) {
        canvas.drawPath(path, fillPaint);
        canvas.drawLine(pts[0], pts[2], crossPaint);
        canvas.drawLine(pts[1], pts[3], crossPaint);
      }
      canvas.drawPath(path, outlinePaint);
    }
  }

  void _drawDashedSegment(Canvas canvas, Offset a, Offset b, Paint paint) {
    final total = (b - a).distance;
    if (total < 1.0) return;
    final dir = (b - a) / total;
    const dashLen = 6.0;
    const gapLen = 4.0;
    var t = 0.0;
    while (t < total) {
      final next = math.min(total, t + dashLen);
      canvas.drawLine(a + dir * t, a + dir * next, paint);
      t += dashLen + gapLen;
    }
  }

  void _drawCenterlineSegment(Canvas canvas, Offset a, Offset b, Paint paint) {
    final total = (b - a).distance;
    if (total < 1.0) return;
    final dir = (b - a) / total;
    const longDash = 10.0;
    const gap = 3.5;
    const dotDash = 2.0;
    var t = 0.0;
    var longPhase = true;
    while (t < total) {
      final seg = longPhase ? longDash : dotDash;
      final next = math.min(total, t + seg);
      canvas.drawLine(a + dir * t, a + dir * next, paint);
      t += seg + gap;
      longPhase = !longPhase;
    }
  }
}
