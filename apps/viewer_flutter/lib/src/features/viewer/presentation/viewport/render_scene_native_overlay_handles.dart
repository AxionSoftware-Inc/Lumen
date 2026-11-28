import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../authoring/application/geometry/wall_authoring_geometry.dart';
import '../../../authoring/application/scene/render_scene_editor.dart';
import '../../../elements/application/parameters/stair_element_parameters.dart';
import 'render_scene_native_overlay_painter.dart';
import 'render_scene_viewport_projection.dart';
import 'render_scene_viewport_types.dart';
import 'room_plan_renderer.dart';

void paintSelectedWallHandles(
    Canvas canvas,
    RenderSceneProjection projection, {
    required RenderScene scene,
    required RenderSceneProjectionMode projectionMode,
    required String? activeElementId,
    required RenderSceneWallArcDraft? draftWallArc,
    double radius = 9.0,
  }) {
    if (!projectionMode.supportsPlanFootprintEditing ||
        activeElementId == null) {
      return;
    }
    final selected = scene.objectByStableId(activeElementId);
    if (selected == null || selected.kindKey != 'wall') {
      return;
    }
    final start = RenderSceneEditor.wallStartPoint(selected);
    final end = RenderSceneEditor.wallEndPoint(selected);
    if (start == null || end == null) {
      return;
    }
    final halo = Paint()
      ..style = PaintingStyle.fill
      ..color = const Color(0x33000000);
    final fill = Paint()
      ..style = PaintingStyle.fill
      ..color = const Color(0xFFFFFFFF);
    final strokeBlue = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..color = const Color(0xFF0284C7);
    final strokeAmber = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..color = const Color(0xFFF59E0B);
    final disallowStart = selected.metadata['disallow_join_start'] == 'true' ||
        selected.metadata['disallow_join_start'] == true;
    final disallowEnd = selected.metadata['disallow_join_end'] == 'true' ||
        selected.metadata['disallow_join_end'] == true;

    final midpoint =
        draftWallArc?.control ?? RenderSceneEditor.wallMidpointPoint(selected);

    void drawHandle(RenderScenePoint point, bool isDisallowed, bool isMidpoint) {
      final screen = projection.project(point).screen;
      canvas.drawCircle(screen, radius + 2.0, halo);
      canvas.drawCircle(screen, radius, fill);
      canvas.drawCircle(screen, radius, isDisallowed ? strokeAmber : strokeBlue);
      if (isDisallowed) {
        final crossPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..color = const Color(0xFFF59E0B);
        canvas.drawLine(
          Offset(screen.dx - 3.5, screen.dy - 3.5),
          Offset(screen.dx + 3.5, screen.dy + 3.5),
          crossPaint,
        );
      }
    }

    drawHandle(start, disallowStart, false);
    drawHandle(end, disallowEnd, false);
    if (midpoint != null) {
      drawHandle(midpoint, false, true);
    }
  }

void paintSelectedStairHandles(
  Canvas canvas,
  RenderSceneProjection projection, {
  required RenderScene scene,
  required RenderSceneProjectionMode projectionMode,
  required String? activeElementId,
  required RenderSceneStairDraft? draftStair,
  double radius = 7.5,
}) {
  if (!projectionMode.supportsPlanFootprintEditing ||
      activeElementId == null) {
    return;
  }
  final selected = scene.objectByStableId(activeElementId);
  if (selected == null || selected.kindKey != 'stair') {
    return;
  }
  final pts = draftStair != null && draftStair.pathPoints.length >= 2
      ? draftStair.pathPoints
      : StairElementParameters.fromObject(selected).pathPoints;
  if (pts.length < 2) return;

  final z = selected.bounds.min.z;
  final screenPts = pts
      .map((p) => projection.project(RenderScenePoint(x: p.x, y: p.y, z: z)).screen)
      .toList(growable: false);

  final linePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.0
    ..color = const Color(0xFF0284C7);
  for (var i = 1; i < screenPts.length; i++) {
    canvas.drawLine(screenPts[i - 1], screenPts[i], linePaint);
  }

  final halo = Paint()
    ..style = PaintingStyle.fill
    ..color = const Color(0x33000000);
  final fill = Paint()
    ..style = PaintingStyle.fill
    ..color = const Color(0xFFFFFFFF);
  final strokeBlue = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.4
    ..color = const Color(0xFF0284C7);
  final strokeAmber = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.0
    ..color = const Color(0xFFF59E0B);

  for (var i = 0; i < screenPts.length; i++) {
    final s = screenPts[i];
    canvas.drawCircle(s, radius + 2.0, halo);
    canvas.drawCircle(s, radius, fill);
    canvas.drawCircle(s, radius, strokeBlue);
  }

  // Draw '+' midpoint handles between segments so any straight or L stair
  // can be bent into a custom multi-flight shape by dragging a midpoint.
  if (draftStair == null) {
    for (var i = 1; i < screenPts.length; i++) {
      final mid = (screenPts[i - 1] + screenPts[i]) * 0.5;
      if ((screenPts[i] - screenPts[i - 1]).distance < 32.0) continue;
      canvas.drawCircle(mid, radius * 0.78, fill);
      canvas.drawCircle(mid, radius * 0.78, strokeAmber);
      canvas.drawLine(
        mid + const Offset(-3.5, 0),
        mid + const Offset(3.5, 0),
        strokeAmber,
      );
      canvas.drawLine(
        mid + const Offset(0, -3.5),
        mid + const Offset(0, 3.5),
        strokeAmber,
      );
    }
  }
}

void paintSelectedWallDimensions(
    Canvas canvas,
    RenderSceneProjection projection, {
    required RenderScene scene,
    required RenderSceneProjectionMode projectionMode,
    required String? activeElementId,
    required ProjectUnitSettings units,
  }) {
    if (projectionMode != RenderSceneProjectionMode.topDown ||
        activeElementId == null) {
      return;
    }
    final selected = scene.objectByStableId(activeElementId);
    if (selected == null || selected.kindKey != 'wall') {
      return;
    }
    final start = RenderSceneEditor.wallStartPoint(selected);
    final end = RenderSceneEditor.wallEndPoint(selected);
    if (start == null || end == null) {
      return;
    }
    final delta = end - start;
    final wallLength = delta.distanceTo(RenderScenePoint.zero());
    if (wallLength <= 0.1) return;

    final axisUnit = delta.scale(1.0 / wallLength);
    final normal = RenderScenePoint(
      x: -axisUnit.y,
      y: axisUnit.x,
      z: 0,
    );
    final thickness = RenderSceneEditor.wallThickness(selected) ?? 0.20;

    final dimOffsetMeters = thickness * 0.5 + 0.38;
    final dimStart = start + normal.scale(dimOffsetMeters);
    final dimEnd = end + normal.scale(dimOffsetMeters);

    final pStart = projection.project(start).screen;
    final pEnd = projection.project(end).screen;
    final pDimStart = projection.project(dimStart).screen;
    final pDimEnd = projection.project(dimEnd).screen;

    final screenLength = (pDimEnd - pDimStart).distance;
    if (screenLength < 24.0) return;

    final dimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..color = const Color(0xFF1E293B);

    final witnessPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = const Color(0xFF64748B);

    final tickPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFF0F172A);

    void drawTick(Offset point, double angle) {
      const tickLen = 5.0;
      final tickAngle = angle + math.pi / 4;
      final dx = math.cos(tickAngle) * tickLen;
      final dy = math.sin(tickAngle) * tickLen;
      canvas.drawLine(point - Offset(dx, dy), point + Offset(dx, dy), tickPaint);
    }

    void drawSegmentLabel(Offset midpoint, double lengthMeters) {
      final text = units.formatLength(lengthMeters);
      final textPainter = TextPainter(
        text: TextSpan(
          text: text,
          style: const TextStyle(
            color: Color(0xFF0F172A),
            fontSize: 10.0,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.1,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      final badgeRect = Rect.fromCenter(
        center: midpoint,
        width: textPainter.width + 10.0,
        height: textPainter.height + 4.0,
      );

      canvas.drawRRect(
        RRect.fromRectAndRadius(badgeRect, const Radius.circular(4.0)),
        Paint()
          ..style = PaintingStyle.fill
          ..color = const Color(0xF8FFFFFF),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(badgeRect, const Radius.circular(4.0)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8
          ..color = const Color(0xFFCBD5E1),
      );
      textPainter.paint(
        canvas,
        Offset(
          midpoint.dx - textPainter.width * 0.5,
          midpoint.dy - textPainter.height * 0.5,
        ),
      );
    }

    final dir = pDimStart - pStart;
    final dirLen = dir.distance;
    final dirUnit = dirLen > 1e-4 ? dir / dirLen : const Offset(0, -1);
    final overshoot = dirUnit * 4.0;
    final startWitnessFrom = pStart + dirUnit * (dirLen * 0.25);
    final endWitnessFrom = pEnd + dirUnit * (dirLen * 0.25);

    canvas.drawLine(startWitnessFrom, pDimStart + overshoot, witnessPaint);
    canvas.drawLine(endWitnessFrom, pDimEnd + overshoot, witnessPaint);

    final angle = math.atan2(pDimEnd.dy - pDimStart.dy, pDimEnd.dx - pDimStart.dx);

    final wallIdStr = '${selected.elementId}';
    final hosted = scene.objects
        .where((o) =>
            (o.kindKey == 'door' || o.kindKey == 'window') &&
            o.metadata['host_wall_id']?.toString() == wallIdStr)
        .toList();

    if (hosted.isEmpty || screenLength < 140.0) {
      canvas.drawLine(pDimStart, pDimEnd, dimPaint);
      drawTick(pDimStart, angle);
      drawTick(pDimEnd, angle);
      drawSegmentLabel((pDimStart + pDimEnd) * 0.5, wallLength);
      return;
    }

    final stops = <(double, bool)>[
      (0.0, false),
    ];
    for (final op in hosted) {
      final off = double.tryParse('${op.metadata['offset_meters'] ?? ''}');
      final w = double.tryParse('${op.metadata['width_meters'] ?? ''}');
      if (off != null && w != null && off > 0 && off < wallLength) {
        final o1 = (off - w * 0.5).clamp(0.0, wallLength);
        final o2 = (off + w * 0.5).clamp(0.0, wallLength);
        if (o1 > 0.05) stops.add((o1, true));
        if (o2 < wallLength - 0.05 && o2 > o1) stops.add((o2, true));
      }
    }
    stops.add((wallLength, false));
    stops.sort((a, b) => a.$1.compareTo(b.$1));

    final filteredStops = <(double, bool)>[stops.first];
    for (var i = 1; i < stops.length; i++) {
      if ((stops[i].$1 - filteredStops.last.$1).abs() > 0.08) {
        filteredStops.add(stops[i]);
      }
    }

    canvas.drawLine(pDimStart, pDimEnd, dimPaint);
    for (var i = 0; i < filteredStops.length; i++) {
      final stop = filteredStops[i];
      final ptWorld = start + axisUnit.scale(stop.$1) + normal.scale(dimOffsetMeters);
      final ptScreen = projection.project(ptWorld).screen;
      drawTick(ptScreen, angle);

      if (stop.$2) {
        final jambBase = start + axisUnit.scale(stop.$1);
        final pJambBase = projection.project(jambBase).screen;
        canvas.drawLine(pJambBase + dirUnit * (dirLen * 0.3), ptScreen + overshoot, witnessPaint);
      }

      if (i > 0) {
        final prevStop = filteredStops[i - 1];
        final segLength = stop.$1 - prevStop.$1;
        final prevPtWorld = start + axisUnit.scale(prevStop.$1) + normal.scale(dimOffsetMeters);
        final prevPtScreen = projection.project(prevPtWorld).screen;
        final segScreenDist = (ptScreen - prevPtScreen).distance;
        if (segScreenDist >= 26.0) {
          drawSegmentLabel((prevPtScreen + ptScreen) * 0.5, segLength);
        }
      }
    }
  }

void paintDraftWallArc(
    Canvas canvas,
    RenderSceneProjection projection, {
    required RenderSceneProjectionMode projectionMode,
    required RenderSceneWallArcDraft? draftWallArc,
  }) {
    if (draftWallArc == null || !projectionMode.supportsPlanFootprintEditing) {
      return;
    }
    final points = draftWallArc.points
        .map((point) => projection.project(point).screen)
        .toList(growable: false);
    if (points.length >= 2) {
      final path = Path()..moveTo(points.first.dx, points.first.dy);
      for (final point in points.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 14.0
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = const Color(0xFF0EA5E9).withValues(alpha: 0.28),
      );
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = const Color(0xFF0284C7),
      );
    }
    for (final point in <RenderScenePoint?>[
      draftWallArc.start,
      draftWallArc.end,
      draftWallArc.control,
    ]) {
      if (point == null) continue;
      canvas.drawCircle(
        projection.project(point).screen,
        5.5,
        Paint()..color = const Color(0xFF0369A1),
      );
    }
  }

void paintDraftSurface(
    Canvas canvas,
    RenderSceneProjection projection,
    RenderSceneSurfaceDraft surface, {
    required bool nativePalette,
  }) {
    if (surface.points.isEmpty) return;
    final projected = surface.points
        .map((point) => projection.project(point).screen)
        .where((offset) => offset.dx.isFinite && offset.dy.isFinite)
        .toList(growable: false);
    if (projected.isEmpty) return;
    final isBoundarySketch = surface.boundarySketch;
    final strokeColor = isBoundarySketch
        ? const Color(0xFFE11D72)
        : switch (surface.kind) {
            'room-valid' => const Color(0xFF0284C7),
            'room-invalid' => const Color(0xFFD97706),
            'ceiling' when !nativePalette => const Color(0xFF2563EB),
            'roof' when !nativePalette => const Color(0xFFD97706),
            _ => nativePalette
                ? const Color(0xFF2563EB).withValues(alpha: 0.9)
                : const Color(0xFF059669),
          };

    if (projected.length == 1) {
      if (isBoundarySketch) {
        canvas.drawCircle(
          projected.first,
          6.0,
          Paint()
            ..style = PaintingStyle.fill
            ..color = strokeColor,
        );
        canvas.drawCircle(
          projected.first,
          6.0,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0
            ..color = const Color(0xFFFFFFFF),
        );
      }
      return;
    }
    final fillColor = isBoundarySketch
        ? const Color(0xFFFFD1E4).withValues(alpha: 0.28)
        : switch (surface.kind) {
            'room-valid' => const Color(0xFF0EA5E9).withValues(alpha: 0.25),
            'room-invalid' => const Color(0xFFF59E0B).withValues(alpha: 0.28),
            'ceiling' when !nativePalette =>
              const Color(0xFF60A5FA).withValues(alpha: 0.18),
            'roof' when !nativePalette =>
              const Color(0xFFF59E0B).withValues(alpha: 0.18),
            _ => nativePalette
                ? const Color(0xFF2563EB).withValues(alpha: 0.10)
                : const Color(0xFF10B981).withValues(alpha: 0.18),
          };
    final committedCount = (surface.committedPointCount ?? projected.length)
        .clamp(0, projected.length);
    final committed = projected.take(committedCount).toList(growable: false);
    final path = Path()..moveTo(projected.first.dx, projected.first.dy);
    for (var index = 1; index < projected.length; index += 1) {
      path.lineTo(projected[index].dx, projected[index].dy);
    }
    if (surface.closed && projected.length >= 3) {
      path.close();
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.fill
          ..color = fillColor,
      );
      if (surface.kind == 'room-valid' || surface.kind == 'room-invalid') {
        final isInvalid = surface.kind == 'room-invalid';
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5
            ..strokeJoin = StrokeJoin.round
            ..color = strokeColor,
        );
        var minX = double.infinity, minY = double.infinity, maxX = double.negativeInfinity, maxY = double.negativeInfinity;
        for (final p in projected) {
          minX = math.min(minX, p.dx);
          minY = math.min(minY, p.dy);
          maxX = math.max(maxX, p.dx);
          maxY = math.max(maxY, p.dy);
        }
        if (minX.isFinite && maxX.isFinite && minY.isFinite && maxY.isFinite) {
          canvas.save();
          canvas.clipPath(path);
          final crossPaint = Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = isInvalid
                ? strokeColor.withValues(alpha: 0.55)
                : strokeColor.withValues(alpha: 0.45);
          canvas.drawLine(Offset(minX, minY), Offset(maxX, maxY), crossPaint);
          canvas.drawLine(Offset(minX, maxY), Offset(maxX, minY), crossPaint);
          canvas.restore();

          final centerX = (minX + maxX) * 0.5;
          final centerY = (minY + maxY) * 0.5;

          final TextSpan textSpan;
          if (isInvalid) {
            textSpan = TextSpan(
              children: [
                TextSpan(
                  text: '⚠️ ${surface.label ?? "Yopiq emas"}\n',
                  style: const TextStyle(
                    color: Color(0xFF92400E),
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const TextSpan(
                  text: 'Xona yopiq emas (Not Enclosed)',
                  style: TextStyle(
                    color: Color(0xFFB45309),
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            );
          } else {
            final tagText = surface.label ?? 'Xona';
            final areaText = surface.areaSquareMeters != null
                ? '${surface.areaSquareMeters!.toStringAsFixed(1)} m²'
                : '';
            textSpan = TextSpan(
              children: [
                TextSpan(
                  text: '$tagText\n',
                  style: const TextStyle(
                    color: Color(0xFF0F172A),
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (areaText.isNotEmpty)
                  TextSpan(
                    text: areaText,
                    style: const TextStyle(
                      color: Color(0xFF0284C7),
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            );
          }
          final textPainter = TextPainter(
            text: textSpan,
            textAlign: TextAlign.center,
            textDirection: TextDirection.ltr,
          )..layout();

          final badgeRect = RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset(centerX, centerY),
              width: textPainter.width + 16.0,
              height: textPainter.height + 10.0,
            ),
            const Radius.circular(6.0),
          );
          // Drop shadow
          canvas.drawRRect(
            badgeRect.shift(const Offset(0, 1.5)),
            Paint()..color = const Color(0x18000000),
          );
          // Background
          canvas.drawRRect(
            badgeRect,
            Paint()
              ..style = PaintingStyle.fill
              ..color = isInvalid
                  ? const Color(0xFFFEF3C7)
                  : const Color(0xFFFFFFFF).withValues(alpha: 0.95),
          );
          // Border
          canvas.drawRRect(
            badgeRect,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5
              ..color = strokeColor,
          );
          textPainter.paint(
            canvas,
            Offset(centerX - textPainter.width * 0.5, centerY - textPainter.height * 0.5),
          );
        }
      }
    }
    if (isBoundarySketch && !surface.closed && committed.length >= 2) {
      final committedPath = Path()
        ..moveTo(committed.first.dx, committed.first.dy);
      for (final point in committed.skip(1)) {
        committedPath.lineTo(point.dx, point.dy);
      }
      canvas.drawPath(
        committedPath,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.0
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = strokeColor,
      );
      if (projected.length > committed.length) {
        canvas.drawLine(
          committed.last,
          projected.last,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.0
            ..strokeCap = StrokeCap.round
            ..color = strokeColor.withValues(alpha: 0.62),
        );
      }
    } else {
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isBoundarySketch
              ? 3.0
              : (nativePalette ? 2.2 : 2.0)
          ..strokeJoin = StrokeJoin.round
          ..color = strokeColor,
      );
    }
    for (var index = 0; index < projected.length; index += 1) {
      final point = projected[index];
      if (isBoundarySketch && index >= committedCount) {
        canvas.drawCircle(
          point,
          8.0,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0
            ..color = strokeColor.withValues(alpha: 0.75),
        );
        canvas.drawCircle(point, 4.5, Paint()..color = Colors.white);
        canvas.drawCircle(
          point,
          4.5,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0
            ..color = strokeColor,
        );
      } else if (surface.kind != 'room-valid') {
        canvas.drawCircle(
          point,
          isBoundarySketch ? 5.5 : 4.5,
          Paint()..color = strokeColor,
        );
      }
    }
    if (isBoundarySketch && !surface.closed && projected.length >= 3) {
      canvas.drawCircle(
        projected.first,
        10.0,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..color = strokeColor.withValues(alpha: 0.58),
      );
    }
    if (!nativePalette && surface.kind == 'roof' && projected.length >= 3) {
      final center = Offset(
        projected.fold<double>(0.0, (sum, point) => sum + point.dx) /
            projected.length,
        projected.fold<double>(0.0, (sum, point) => sum + point.dy) /
            projected.length,
      );
      if (center.dx.isFinite && center.dy.isFinite) {
        final directionPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.round
          ..color = strokeColor.withValues(alpha: 0.9);
        for (final point in projected) {
          if (point.dx.isFinite && point.dy.isFinite) {
            canvas.drawLine(point, center, directionPaint);
          }
        }
        canvas.drawCircle(center, 4.0, Paint()..color = strokeColor);
      }
    }
  }

