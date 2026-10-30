import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../authoring/application/scene/render_scene_editor.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import 'render_scene_viewport_projection.dart';
import 'render_scene_viewport_types.dart';
import '../../../authoring/application/geometry/wall_authoring_geometry.dart';

class NativeDraftOverlayPainter extends CustomPainter {
  NativeDraftOverlayPainter({
    required this.scene,
    required this.projectionMode,
    required this.interactionMode,
    this.units = const ProjectUnitSettings.defaults(),
    required this.orbitProjectionStyle,
    required this.camera,
    required this.planCamera,
    required this.draftWallStart,
    required this.draftWallEnd,
    required this.draftWallArc,
    required this.draftOpening,
    required this.draftSurface,
    required this.pickedWallIds,
    required this.visibleKinds,
    required this.wallThicknessMeters,
    required this.activeElementId,
    required this.selectedLevelId,
    this.draftWallEditElementId,
  });

  final RenderScene scene;
  final RenderSceneProjectionMode projectionMode;
  final RenderSceneInteractionMode interactionMode;
  final ProjectUnitSettings units;
  final RenderSceneOrbitProjectionStyle orbitProjectionStyle;
  final RenderSceneCameraState camera;
  final RenderScenePlanCameraState planCamera;
  final RenderScenePoint? draftWallStart;
  final RenderScenePoint? draftWallEnd;
  final RenderSceneWallArcDraft? draftWallArc;
  final RenderSceneOpeningDraft? draftOpening;
  final RenderSceneSurfaceDraft? draftSurface;
  final Set<int> pickedWallIds;
  final Set<String> visibleKinds;
  final double wallThicknessMeters;
  final String? activeElementId;
  final int? selectedLevelId;
  final int? draftWallEditElementId;

  bool get _hasActiveOverlayContent =>
      (projectionMode.supportsPlanFootprintEditing &&
          activeElementId != null) ||
      (draftSurface != null && draftSurface!.points.length >= 2) ||
      pickedWallIds.isNotEmpty ||
      (draftOpening != null && draftOpening!.hostWallId != null) ||
      (draftWallArc != null && projectionMode.supportsPlanFootprintEditing) ||
      (draftWallStart != null && draftWallEnd != null);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 1 || size.height <= 1 || !_hasActiveOverlayContent) {
      return;
    }
    final projection = RenderSceneProjection(
      sceneBounds: scene.bounds,
      canvasSize: size,
      projectionMode: projectionMode,
      orbitProjectionStyle: orbitProjectionStyle,
      planCamera: planCamera,
      camera: camera,
      padding: 48.0,
    );

    // The Android model is a platform view, so the regular fallback painter
    // is not above it. Keep the same two endpoint handles in this lightweight
    // overlay; selection and drag feedback therefore remain visible on the
    // real tablet renderer as well.
    paintSelectedWallHandles(
      canvas,
      projection,
      scene: scene,
      projectionMode: projectionMode,
      activeElementId: activeElementId,
      draftWallArc: draftWallArc,
      radius: 7.0,
    );

    final surface = draftSurface;
    if (surface != null) {
      paintDraftSurface(
        canvas,
        projection,
        surface,
        nativePalette: true,
      );
    }

    // Keep each picked wall visible independently. This is important before
    // a closed footprint exists, and makes an accidental repeated pick clear.
    for (final wallId in pickedWallIds) {
      final wall = scene.objectById(wallId);
      if (wall == null || wall.kindKey != 'wall') {
        continue;
      }
      final start = RenderSceneEditor.wallStartPoint(wall);
      final end = RenderSceneEditor.wallEndPoint(wall);
      final thickness = RenderSceneEditor.wallThickness(wall);
      if (start == null || end == null || thickness == null) continue;
      _drawWallBand(
        canvas,
        projection,
        start,
        end,
        thickness,
        fillColor: const Color(0xFF2563EB).withValues(alpha: 0.34),
        strokeColor: const Color(0xFF1D4ED8),
        strokeWidth: 3.0,
      );
    }

    final opening = draftOpening;
    if (opening != null && opening.hostWallId != null) {
      final host = scene.objectById(opening.hostWallId);
      final start =
          host == null ? null : RenderSceneEditor.wallStartPoint(host);
      final end = host == null ? null : RenderSceneEditor.wallEndPoint(host);
      final thickness =
          host == null ? null : RenderSceneEditor.wallThickness(host);
      if (start != null && end != null && thickness != null) {
        final axis = end - start;
        final length = axis.distanceTo(RenderScenePoint.zero());
        if (length > 1e-8) {
          final axisUnit = axis.scale(1.0 / length);
          final normal = RenderScenePoint(
            x: -axisUnit.y,
            y: axisUnit.x,
            z: 0,
          );
          final center = start + axisUnit.scale(opening.offsetMeters);
          final halfWidth = opening.widthMeters * 0.5;
          final first = center - axisUnit.scale(halfWidth);
          final second = center + axisUnit.scale(halfWidth);
          final halfThickness = thickness * 0.5;
          final corners = <RenderScenePoint>[
            first + normal.scale(halfThickness),
            second + normal.scale(halfThickness),
            second - normal.scale(halfThickness),
            first - normal.scale(halfThickness),
          ].map((point) => projection.project(point).screen).toList();
          final cutPath = Path()
            ..moveTo(corners[0].dx, corners[0].dy)
            ..lineTo(corners[1].dx, corners[1].dy)
            ..lineTo(corners[2].dx, corners[2].dy)
            ..lineTo(corners[3].dx, corners[3].dy)
            ..close();
          canvas.drawPath(
            cutPath,
            Paint()
              ..style = PaintingStyle.fill
              ..color = const Color(0xFFF5F8F6),
          );
          final p0 = projection.project(first).screen;
          final p1 = projection.project(second).screen;
          final pc = projection.project(center).screen;
          final openEnd = projection
              .project(first + normal.scale(opening.widthMeters))
              .screen;
          final paint = Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0
            ..strokeCap = StrokeCap.square
            ..color = opening.valid
                ? const Color(0xFF2563EB)
                : const Color(0xFFD97706);
          canvas.drawLine(p0, p1, paint);
          if (opening.kind.toLowerCase() == 'window') {
            final leftOpen =
                projection.project(first + normal.scale(halfWidth)).screen;
            final rightOpen =
                projection.project(second + normal.scale(halfWidth)).screen;
            canvas.drawLine(p0, leftOpen, paint);
            canvas.drawLine(p1, rightOpen, paint);
          } else {
            canvas.drawLine(p0, openEnd, paint);
            final radius = (p1 - p0).distance;
            if (radius > 1.0) {
              final startAngle = math.atan2(p1.dy - p0.dy, p1.dx - p0.dx);
              final endAngle =
                  math.atan2(openEnd.dy - p0.dy, openEnd.dx - p0.dx);
              var sweep = endAngle - startAngle;
              while (sweep > math.pi) {
                sweep -= math.pi * 2;
              }
              while (sweep < -math.pi) {
                sweep += math.pi * 2;
              }
              canvas.drawArc(
                Rect.fromCircle(center: p0, radius: radius),
                startAngle,
                sweep,
                false,
                paint,
              );
            }
          }
          canvas.drawCircle(pc, 3.0, Paint()..color = paint.color);
        }
      }
    }

    final start = draftWallStart;
    final end = draftWallEnd;
    paintDraftWallArc(
      canvas,
      projection,
      projectionMode: projectionMode,
      draftWallArc: draftWallArc,
    );
    if (start == null || end == null || start.distanceTo(end) <= 1e-6) {
      return;
    }
    _drawWallBand(
      canvas,
      projection,
      start,
      end,
      wallThicknessMeters,
      fillColor: const Color(0xFF0EA5E9).withValues(alpha: 0.28),
      strokeColor: const Color(0xFF0284C7),
      strokeWidth: 2.6,
    );
    final a = projection.project(start).screen;
    final b = projection.project(end).screen;
    final endpointPaint = Paint()..color = const Color(0xFF0369A1);
    canvas.drawCircle(a, 5.5, endpointPaint);
    canvas.drawCircle(b, 5.5, endpointPaint);
    canvas.drawLine(
      a,
      b,
      Paint()
        ..color = const Color(0xFFE0F2FE)
        ..strokeWidth = 1.4,
    );
    paintWallLengthLabel(
      canvas,
      Offset((a.dx + b.dx) * 0.5, (a.dy + b.dy) * 0.5),
      WallAuthoringGeometry.formatWallLengthMeters(
        start.distanceTo(end),
        units: units,
      ),
    );
    if (projectionMode == RenderSceneProjectionMode.topDown &&
        (interactionMode == RenderSceneInteractionMode.addWall ||
            draftWallEditElementId != null)) {
      paintDraftWallAngle(
        canvas,
        projection,
        start,
        end,
        scene: scene,
        excludeWallId: draftWallEditElementId,
        levelId: selectedLevelId,
      );
    }
  }

  static void paintSelectedWallHandles(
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

  static void paintSelectedWallDimensions(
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

  static void paintDraftWallArc(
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

  static void paintDraftSurface(
    Canvas canvas,
    RenderSceneProjection projection,
    RenderSceneSurfaceDraft surface, {
    required bool nativePalette,
  }) {
    if (surface.points.length < 2) return;
    final projected = surface.points
        .map((point) => projection.project(point).screen)
        .where((offset) => offset.dx.isFinite && offset.dy.isFinite)
        .toList(growable: false);
    if (projected.length < 2) return;
    final isBoundarySketch = surface.boundarySketch;
    final strokeColor = isBoundarySketch
        ? const Color(0xFFE11D72)
        : switch (surface.kind) {
            'room-valid' => const Color(0xFF0284C7),
            'room-invalid' => const Color(0xFFDC2626),
            'ceiling' when !nativePalette => const Color(0xFF2563EB),
            'roof' when !nativePalette => const Color(0xFFD97706),
            _ => nativePalette
                ? const Color(0xFF2563EB).withValues(alpha: 0.9)
                : const Color(0xFF059669),
          };
    final fillColor = isBoundarySketch
        ? const Color(0xFFFFD1E4).withValues(alpha: 0.28)
        : switch (surface.kind) {
            'room-valid' => const Color(0xFF0EA5E9).withValues(alpha: 0.25),
            'room-invalid' => const Color(0xFFEF4444).withValues(alpha: 0.22),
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
      if (surface.kind == 'room-valid') {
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
            ..color = strokeColor.withValues(alpha: 0.45);
          canvas.drawLine(Offset(minX, minY), Offset(maxX, maxY), crossPaint);
          canvas.drawLine(Offset(minX, maxY), Offset(maxX, minY), crossPaint);
          canvas.restore();

          final centerX = (minX + maxX) * 0.5;
          final centerY = (minY + maxY) * 0.5;
          final tagText = surface.label ?? 'Room';
          final areaText = surface.areaSquareMeters != null
              ? '${surface.areaSquareMeters!.toStringAsFixed(1)} m²'
              : '';
          final textSpan = TextSpan(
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
                    color: Color(0xFF475569),
                    fontSize: 10,
                    fontWeight: FontWeight.w500,
                  ),
                ),
            ],
          );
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
          canvas.drawRRect(
            badgeRect,
            Paint()
              ..style = PaintingStyle.fill
              ..color = const Color(0xFFFFFFFF).withValues(alpha: 0.95),
          );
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

  static void paintDraftWallAngle(
    Canvas canvas,
    RenderSceneProjection projection,
    RenderScenePoint start,
    RenderScenePoint end, {
    required RenderScene scene,
    required int? excludeWallId,
    required int? levelId,
  }) {
    final preview = WallAuthoringGeometry.findDraftAngle(
      scene: scene,
      start: start,
      end: end,
      excludeWallId: excludeWallId,
      levelId: levelId,
    );
    if (preview == null) return;

    final vertex = projection.project(preview.vertex).screen;
    final wallPoint = projection.project(preview.wallPoint).screen;
    final referencePoint = projection.project(preview.referencePoint).screen;
    final firstAngle = math.atan2(
      wallPoint.dy - vertex.dy,
      wallPoint.dx - vertex.dx,
    );
    final secondAngle = math.atan2(
      referencePoint.dy - vertex.dy,
      referencePoint.dx - vertex.dx,
    );
    var sweep = secondAngle - firstAngle;
    while (sweep > math.pi) {
      sweep -= math.pi * 2;
    }
    while (sweep < -math.pi) {
      sweep += math.pi * 2;
    }
    if (sweep.abs() < 0.04 || sweep.abs() > math.pi - 0.04) return;

    const radius = 25.0;
    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFF7C3AED);
    canvas.drawArc(
      Rect.fromCircle(center: vertex, radius: radius),
      firstAngle,
      sweep,
      false,
      arcPaint,
    );

    final midpointAngle = firstAngle + sweep * 0.5;
    final labelCenter = vertex +
        Offset(
              math.cos(midpointAngle),
              math.sin(midpointAngle),
            ) *
            (radius + 13);
    final painter = TextPainter(
      text: TextSpan(
        text: '${preview.degrees.round()}°',
        style: const TextStyle(
          color: Color(0xFF4C1D95),
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final rect = Rect.fromCenter(
      center: labelCenter,
      width: painter.width + 12,
      height: painter.height + 8,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(7)),
      Paint()..color = const Color(0xFFF5F3FF).withValues(alpha: 0.96),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(7)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = const Color(0xFFC4B5FD),
    );
    painter.paint(canvas, rect.topLeft + const Offset(6, 4));
  }

  static void paintWallLengthLabel(
    Canvas canvas,
    Offset midpoint,
    String text,
  ) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          color: Color(0xFF0F172A),
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final rect = Rect.fromCenter(
      center: midpoint + const Offset(0, -22),
      width: painter.width + 16,
      height: painter.height + 10,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(7)),
      Paint()..color = const Color(0xFFF8FAFC).withValues(alpha: 0.96),
    );
    painter.paint(canvas, rect.topLeft + const Offset(8, 5));
  }

  void _drawWallBand(
    Canvas canvas,
    RenderSceneProjection projection,
    RenderScenePoint start,
    RenderScenePoint end,
    double thickness, {
    required Color fillColor,
    required Color strokeColor,
    required double strokeWidth,
  }) {
    final delta = end - start;
    final length = math.sqrt(delta.x * delta.x + delta.y * delta.y);
    if (length <= 1e-6) return;
    final normal = RenderScenePoint(
      x: -delta.y / length,
      y: delta.x / length,
      z: 0,
    ).scale(thickness.abs() * 0.5);
    final corners = <RenderScenePoint>[
      start + normal,
      end + normal,
      end - normal,
      start - normal,
    ];
    final points = corners
        .map((point) => projection.project(point).screen)
        .toList(growable: false);
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final point in points.skip(1)) {
      path.lineTo(point.dx, point.dy);
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.fill
        ..color = fillColor,
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeJoin = StrokeJoin.round
        ..color = strokeColor,
    );
  }

  @override
  bool shouldRepaint(covariant NativeDraftOverlayPainter oldDelegate) {
    if (!_hasActiveOverlayContent && !oldDelegate._hasActiveOverlayContent) {
      return false;
    }
    return oldDelegate.scene != scene ||
        oldDelegate.projectionMode != projectionMode ||
        oldDelegate.interactionMode != interactionMode ||
        oldDelegate.orbitProjectionStyle != orbitProjectionStyle ||
        oldDelegate.camera != camera ||
        oldDelegate.planCamera != planCamera ||
        oldDelegate.draftWallStart != draftWallStart ||
        oldDelegate.draftWallEnd != draftWallEnd ||
        oldDelegate.draftWallArc != draftWallArc ||
        oldDelegate.draftOpening != draftOpening ||
        oldDelegate.draftSurface != draftSurface ||
        !setEquals(oldDelegate.pickedWallIds, pickedWallIds) ||
        oldDelegate.wallThicknessMeters != wallThicknessMeters ||
        oldDelegate.units != units ||
        oldDelegate.activeElementId != activeElementId ||
        oldDelegate.selectedLevelId != selectedLevelId ||
        oldDelegate.draftWallEditElementId != draftWallEditElementId;
  }
}
