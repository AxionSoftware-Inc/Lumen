import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../authoring/application/scene/render_scene_editor.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import 'render_scene_viewport_controller.dart';
import 'render_scene_viewport_projection.dart';
import 'render_scene_viewport_types.dart';
import '../../../authoring/application/geometry/wall_authoring_geometry.dart';
import 'room_plan_renderer.dart';
import 'painters/plan_annotations_mixin.dart';
import 'painters/plan_stairs_mixin.dart';

import 'render_scene_level_overlay.dart';
import 'render_scene_native_overlay_handles.dart' as handles;
import 'render_scene_viewport_planar.dart';

class NativeDraftOverlayPainter extends CustomPainter {
  NativeDraftOverlayPainter({
    this.controller,
    super.repaint,
    required this.scene,
    required this.projectionMode,
    required this.interactionMode,
    this.units = const ProjectUnitSettings.defaults(),
    required this.orbitProjectionStyle,
    RenderSceneCameraState? camera,
    RenderScenePlanCameraState? planCamera,
    RenderScenePoint? draftWallStart,
    RenderScenePoint? draftWallEnd,
    RenderSceneWallArcDraft? draftWallArc,
    RenderSceneOpeningDraft? draftOpening,
    RenderSceneSurfaceDraft? draftSurface,
    required this.pickedWallIds,
    required this.visibleKinds,
    required this.wallThicknessMeters,
    String? activeElementId,
    int? selectedLevelId,
    this.draftWallEditElementId,
    this.scaleDenominator = 100,
  })  : _camera = camera,
        _planCamera = planCamera,
        _draftWallStart = draftWallStart,
        _draftWallEnd = draftWallEnd,
        _draftWallArc = draftWallArc,
        _draftOpening = draftOpening,
        _draftSurface = draftSurface,
        _activeElementId = activeElementId,
        _selectedLevelId = selectedLevelId;

  final RenderSceneViewportController? controller;
  final RenderScene scene;
  final RenderSceneProjectionMode projectionMode;
  final RenderSceneInteractionMode interactionMode;
  final ProjectUnitSettings units;
  final RenderSceneOrbitProjectionStyle orbitProjectionStyle;
  final RenderSceneCameraState? _camera;
  final RenderScenePlanCameraState? _planCamera;
  final RenderScenePoint? _draftWallStart;
  final RenderScenePoint? _draftWallEnd;
  final RenderSceneWallArcDraft? _draftWallArc;
  final RenderSceneOpeningDraft? _draftOpening;
  final RenderSceneSurfaceDraft? _draftSurface;
  final Set<int> pickedWallIds;
  final Set<String> visibleKinds;
  final double wallThicknessMeters;
  final String? _activeElementId;
  final int? _selectedLevelId;
  final int? draftWallEditElementId;
  final int scaleDenominator;

  RenderScenePlanCameraState get planCamera =>
      controller?.planCamera ?? _planCamera!;
  RenderSceneCameraState get camera =>
      controller?.camera ?? _camera!;
  RenderScenePoint? get draftWallStart =>
      controller?.draftWallStart ?? _draftWallStart;
  RenderScenePoint? get draftWallEnd =>
      controller?.draftWallEnd ?? _draftWallEnd;
  List<({RenderScenePoint start, RenderScenePoint end})>? get draftJoinedWalls =>
      controller?.draftJoinedWalls;
  RenderSceneWallArcDraft? get draftWallArc =>
      controller?.draftWallArc ?? _draftWallArc;
  RenderSceneOpeningDraft? get draftOpening =>
      controller?.draftOpening ?? _draftOpening;
  RenderSceneSurfaceDraft? get draftSurface =>
      controller?.draftSurface ?? _draftSurface;
  RenderSceneSection? get draftSection => controller?.draftSection;
  RenderSceneCameraDraft? get draftCamera => controller?.draftCamera;
  RenderSceneStairDraft? get draftStair => controller?.draftStair;
  String? get activeElementId =>
      controller?.activeElementId ?? _activeElementId;
  int? get selectedLevelId =>
      controller?.selectedLevelId ?? _selectedLevelId;

  bool get _hasActiveOverlayContent =>
      (projectionMode.supportsPlanFootprintEditing &&
          activeElementId != null) ||
      (draftSurface != null && draftSurface!.points.isNotEmpty) ||
      (draftStair != null && draftStair!.pathPoints.isNotEmpty) ||
      (projectionMode == RenderSceneProjectionMode.topDown &&
          (RoomPlanRenderer.hasRooms(scene) ||
              scene.sections.isNotEmpty ||
              draftSection != null ||
              draftCamera != null)) ||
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

    // Draw 2D plan rooms and Revit room tags on top of native renderer
    if (projectionMode == RenderSceneProjectionMode.topDown) {
      RoomPlanRenderer.drawPlanRooms(
        canvas: canvas,
        projection: projection,
        scene: scene,
        objects: scene.objects,
        selectedLevelId: selectedLevelId,
        selectedElementIds: controller?.selectedElementIds ?? const <String>{},
        highlightedElementId: controller?.highlightedElementId,
      );
      if (controller?.settings.showRoomTags ?? true) {
        RoomPlanRenderer.drawPlanRoomTags(
          canvas: canvas,
          projection: projection,
          scene: scene,
          objects: scene.objects,
          selectedLevelId: selectedLevelId,
          selectedElementIds: controller?.selectedElementIds ?? const <String>{},
          highlightedElementId: controller?.highlightedElementId,
          scaleDenominator: scaleDenominator,
        );
      }
      final sectionZ =
          scene.levelById(selectedLevelId)?.elevationMeters ?? 0.0;
      for (final section in scene.sections) {
        paintPlanSectionGuide(
          canvas,
          projection,
          section,
          sectionZ,
          isDraft: false,
        );
      }
      if (draftSection != null) {
        paintPlanSectionGuide(
          canvas,
          projection,
          draftSection!,
          sectionZ,
          isDraft: true,
        );
      }
      if (draftCamera != null) {
        paintPlanCameraDraft(
          canvas,
          projection,
          draftCamera!,
          sectionZ,
        );
      }
      if (draftStair != null && draftStair!.pathPoints.isNotEmpty) {
        paintPlanStairDraft(canvas, projection, draftStair!, sectionZ);
      }
    }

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
    paintSelectedDatumGuideHandles(
      canvas: canvas,
      projection: projection,
      scene: scene,
      projectionMode: projectionMode,
      selectedDatumGuideId: controller?.selectedDatumGuideId,
      selectedLevelId: controller?.selectedLevelId,
      draftDatumStart: controller?.draftDatumStart,
      draftDatumEnd: controller?.draftDatumEnd,
      radius: 7.0,
    );
    handles.paintSelectedStairHandles(
      canvas,
      projection,
      scene: scene,
      projectionMode: projectionMode,
      activeElementId: activeElementId,
      draftStair: draftStair,
      radius: 7.5,
    );

    final surface = draftSurface;
    if (surface != null && surface.points.isNotEmpty) {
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
      if (host != null && start != null && end != null && thickness != null) {
        final curved = host.metadata['curve_kind'] == 'arc' ||
            RenderSceneEditor.wallCenterlinePoints(host).length > 2;
        final RenderScenePoint center;
        final RenderScenePoint axisUnit;
        if (curved) {
          final curvePt =
              RenderSceneEditor.wallPointAtOffset(host, opening.offsetMeters);
          final curveTan =
              RenderSceneEditor.wallTangentAtOffset(host, opening.offsetMeters);
          center = curvePt ?? (start + (end - start).scale(0.5));
          final axisLength = (end - start).distanceTo(RenderScenePoint.zero());
          axisUnit = curveTan ??
              (axisLength > 1e-8
                  ? (end - start).scale(1.0 / axisLength)
                  : const RenderScenePoint(x: 1, y: 0, z: 0));
        } else {
          final axis = end - start;
          final length = axis.distanceTo(RenderScenePoint.zero());
          if (length > 1e-8) {
            axisUnit = axis.scale(1.0 / length);
            center = start + axisUnit.scale(opening.offsetMeters);
          } else {
            axisUnit = const RenderScenePoint(x: 1, y: 0, z: 0);
            center = start;
          }
        }
        final normal = RenderScenePoint(
          x: -axisUnit.y,
          y: axisUnit.x,
          z: 0,
        );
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

    final start = draftWallStart;
    final end = draftWallEnd;
    if (start != null &&
        end != null &&
        projectionMode.isElevation &&
        (interactionMode == RenderSceneInteractionMode.addLevel ||
            interactionMode == RenderSceneInteractionMode.moveLevel)) {
      paintDraftLevelDatumLine(
        canvas: canvas,
        projection: projection,
        start: start,
        end: end,
        units: units,
      );
      return;
    }
    paintDraftWallArc(
      canvas,
      projection,
      projectionMode: projectionMode,
      draftWallArc: draftWallArc,
    );
    if (start == null || end == null || start.distanceTo(end) <= 1e-6) {
      return;
    }
    final joinedWalls = draftJoinedWalls;
    if (joinedWalls != null && joinedWalls.isNotEmpty) {
      for (final joined in joinedWalls) {
        if (joined.start.distanceTo(joined.end) <= 1e-6) continue;
        _drawWallBand(
          canvas,
          projection,
          joined.start,
          joined.end,
          wallThicknessMeters,
          fillColor: const Color(0xFF0EA5E9).withValues(alpha: 0.22),
          strokeColor: const Color(0xFF0284C7).withValues(alpha: 0.70),
          strokeWidth: 2.0,
        );
        final ja = projection.project(joined.start).screen;
        final jb = projection.project(joined.end).screen;
        final jPaint = Paint()..color = const Color(0xFF0369A1);
        canvas.drawCircle(ja, 4.0, jPaint);
        canvas.drawCircle(jb, 4.0, jPaint);
      }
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
  }) =>
      handles.paintSelectedWallHandles(
        canvas,
        projection,
        scene: scene,
        projectionMode: projectionMode,
        activeElementId: activeElementId,
        draftWallArc: draftWallArc,
        radius: radius,
      );

  static void paintSelectedWallDimensions(
    Canvas canvas,
    RenderSceneProjection projection, {
    required RenderScene scene,
    required RenderSceneProjectionMode projectionMode,
    required String? activeElementId,
    required ProjectUnitSettings units,
  }) =>
      handles.paintSelectedWallDimensions(
        canvas,
        projection,
        scene: scene,
        projectionMode: projectionMode,
        activeElementId: activeElementId,
        units: units,
      );

  static void paintDraftWallArc(
    Canvas canvas,
    RenderSceneProjection projection, {
    required RenderSceneProjectionMode projectionMode,
    required RenderSceneWallArcDraft? draftWallArc,
  }) =>
      handles.paintDraftWallArc(
        canvas,
        projection,
        projectionMode: projectionMode,
        draftWallArc: draftWallArc,
      );

  static void paintDraftSurface(
    Canvas canvas,
    RenderSceneProjection projection,
    RenderSceneSurfaceDraft surface, {
    required bool nativePalette,
  }) =>
      handles.paintDraftSurface(
        canvas,
        projection,
        surface,
        nativePalette: nativePalette,
      );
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
        oldDelegate.draftSection != draftSection ||
        oldDelegate.draftCamera != draftCamera ||
        oldDelegate.draftStair != draftStair ||
        !setEquals(oldDelegate.pickedWallIds, pickedWallIds) ||
        oldDelegate.wallThicknessMeters != wallThicknessMeters ||
        oldDelegate.units != units ||
        oldDelegate.activeElementId != activeElementId ||
        oldDelegate.selectedLevelId != selectedLevelId ||
        oldDelegate.draftWallEditElementId != draftWallEditElementId ||
        oldDelegate.scaleDenominator != scaleDenominator;
  }
}
