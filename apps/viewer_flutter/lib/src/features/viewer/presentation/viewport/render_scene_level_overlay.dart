import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../authoring/application/geometry/datum_guide_editor.dart';
import 'render_scene_viewport_controller.dart';
import 'render_scene_viewport_planar.dart';
import 'render_scene_viewport_projection.dart';
import 'render_scene_viewport_types.dart';

@immutable
class RenderSceneLevelOverlayEntry {
  const RenderSceneLevelOverlayEntry({
    required this.level,
    required this.lineStart,
    required this.lineEnd,
    required this.labelOrigin,
    required this.hitBounds,
    this.headCenter,
  });

  final RenderSceneLevel level;
  final Offset lineStart;
  final Offset lineEnd;
  final Offset labelOrigin;
  final Rect hitBounds;
  final Offset? headCenter;
}

/// Paints level annotations from the same projection/camera state as the
/// viewport. Native Android rendering can still own the model pixels, but it
/// must not maintain a second, drifting level-overlay camera for elevations or
/// sections.
///
/// [FIX: Elevation/Section Pan & Zoom Level Sync]
/// CustomPainter repaints on camera gestures by listening to [controller] via [repaint].
/// It reads live [planCamera] and [camera] from the viewport controller to stay in
/// perfect sync with native Filament orthographic projection.
final class RenderSceneLevelOverlayPainter extends CustomPainter {
  const RenderSceneLevelOverlayPainter({
    this.controller,
    super.repaint,
    required this.scene,
    required this.projectionMode,
    required this.orbitProjectionStyle,
    RenderScenePlanCameraState? planCamera,
    RenderSceneCameraState? camera,
    required this.selectedLevelId,
    this.padding = 48.0,
    this.units = const ProjectUnitSettings.defaults(),
  })  : _planCamera = planCamera,
        _camera = camera;

  final RenderSceneViewportController? controller;
  final RenderScene scene;
  final RenderSceneProjectionMode projectionMode;
  final RenderSceneOrbitProjectionStyle orbitProjectionStyle;
  final RenderScenePlanCameraState? _planCamera;
  final RenderSceneCameraState? _camera;
  final int? selectedLevelId;
  final double padding;
  final ProjectUnitSettings units;

  RenderScenePlanCameraState get planCamera =>
      controller?.planCamera ?? _planCamera!;
  RenderSceneCameraState get camera => controller?.camera ?? _camera!;

  @override
  void paint(Canvas canvas, Size size) {
    if (!projectionMode.isElevation || size.width <= 1 || size.height <= 1) {
      return;
    }
    final projection = RenderSceneProjection(
      sceneBounds: scene.bounds,
      canvasSize: size,
      projectionMode: projectionMode,
      orbitProjectionStyle: orbitProjectionStyle,
      planCamera: planCamera,
      camera: camera,
      padding: padding,
    );
    paintLevelOverlayEntries(
      canvas: canvas,
      scene: scene,
      projectionMode: projectionMode,
      projection: projection,
      selectedLevelId: selectedLevelId,
      units: units,
    );
  }

  @override
  bool shouldRepaint(covariant RenderSceneLevelOverlayPainter oldDelegate) =>
      scene != oldDelegate.scene ||
      projectionMode != oldDelegate.projectionMode ||
      orbitProjectionStyle != oldDelegate.orbitProjectionStyle ||
      planCamera != oldDelegate.planCamera ||
      camera != oldDelegate.camera ||
      selectedLevelId != oldDelegate.selectedLevelId ||
      padding != oldDelegate.padding ||
      units != oldDelegate.units;
}

void paintLevelOverlayEntries({
  required Canvas canvas,
  required RenderScene scene,
  required RenderSceneProjectionMode projectionMode,
  required RenderSceneProjection projection,
  required int? selectedLevelId,
  required ProjectUnitSettings units,
}) {
  final overlays = buildLevelOverlayEntries(
    scene: scene,
    projectionMode: projectionMode,
    projection: projection,
  );
  if (overlays.isEmpty) return;
  const textStyle = TextStyle(
    color: Color(0xFF334155),
    fontSize: 11,
    fontWeight: FontWeight.w600,
  );
  final paintedLabelYs = <double>[];
  for (final overlay in overlays) {
    final selected = overlay.level.levelId == selectedLevelId;
    final color =
        (selected ? const Color(0xFF2563EB) : const Color(0xFF0F766E))
            .withValues(alpha: 0.96);
    _drawLevelDashedLine(
      canvas,
      overlay.lineStart,
      overlay.lineEnd,
      Paint()
        ..color = color
        ..strokeWidth = selected ? 3.0 : 1.6,
    );
    final labelY = overlay.labelOrigin.dy;
    final collidesWithExistingLabel = !selected &&
        paintedLabelYs.any((prevY) => (prevY - labelY).abs() < 16.0);
    if (collidesWithExistingLabel) {
      continue;
    }
    paintedLabelYs.add(labelY);
    if (overlay.headCenter != null) {
      _drawLevelDatumHead(
        canvas,
        overlay.headCenter!,
        color,
        selected: selected,
      );
    }
    final painter = TextPainter(
      text: TextSpan(
        text:
            '${overlay.level.name}  ${units.formatLength(overlay.level.elevationMeters)}',
        style: selected
            ? textStyle.copyWith(
                color: const Color(0xFF1D4ED8),
                fontSize: 13,
                fontWeight: FontWeight.bold,
              )
            : textStyle,
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: 220);
    painter.paint(canvas, overlay.labelOrigin);
  }
}

void _drawLevelDatumHead(
  Canvas canvas,
  Offset center,
  Color color, {
  bool selected = false,
}) {
  const radius = 9.0;
  canvas.drawCircle(
    center,
    radius,
    Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill,
  );
  canvas.drawCircle(
    center,
    radius,
    Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = selected ? 2.2 : 1.4,
  );
  final crossPaint = Paint()
    ..color = color
    ..strokeWidth = 1.0;
  canvas.drawLine(
    Offset(center.dx - radius, center.dy),
    Offset(center.dx + radius, center.dy),
    crossPaint,
  );
  canvas.drawLine(
    Offset(center.dx, center.dy - radius),
    Offset(center.dx, center.dy + radius),
    crossPaint,
  );
  final fillPaint = Paint()
    ..color = color
    ..style = PaintingStyle.fill;
  canvas.drawArc(
    Rect.fromCircle(center: center, radius: radius),
    -math.pi / 2,
    math.pi / 2,
    true,
    fillPaint,
  );
  canvas.drawArc(
    Rect.fromCircle(center: center, radius: radius),
    math.pi / 2,
    math.pi / 2,
    true,
    fillPaint,
  );
}

void _drawLevelDashedLine(
  Canvas canvas,
  Offset start,
  Offset end,
  Paint paint,
) {
  final vector = end - start;
  final length = vector.distance;
  if (length <= 1e-6) return;
  final direction = vector / length;
  const dashLength = 12.0;
  const gapLength = 6.0;
  var distance = 0.0;
  while (distance < length) {
    final dashEnd = (distance + dashLength).clamp(0.0, length);
    canvas.drawLine(
      start + direction * distance,
      start + direction * dashEnd,
      paint,
    );
    distance += dashLength + gapLength;
  }
}

List<RenderSceneLevelOverlayEntry> buildLevelOverlayEntries({
  required RenderScene scene,
  required RenderSceneProjectionMode projectionMode,
  required RenderSceneProjection projection,
}) {
  final descriptor = projectionMode.planarDescriptor;
  if (!projectionMode.showLevelsOverlay || descriptor == null || !descriptor.isElevation) {
    return const <RenderSceneLevelOverlayEntry>[];
  }

  final bounds = scene.bounds;
  final horizontalMin = descriptor.minAxis(bounds, descriptor.horizontalAxis) -
      _levelAnnotationMargin(bounds, descriptor);
  final horizontalMax = descriptor.maxAxis(bounds, descriptor.horizontalAxis) +
      _levelAnnotationMargin(bounds, descriptor);

  return scene.levels.map((level) {
    final z = level.elevationMeters;
    final startH = level.extentStart ?? horizontalMin;
    final endH = level.extentEnd ?? horizontalMax;
    final a = projection.project(
      descriptor.pointOnPlane(
        bounds: bounds,
        horizontalValue: startH,
        verticalValue: z,
      ),
    );
    final b = projection.project(
      descriptor.pointOnPlane(
        bounds: bounds,
        horizontalValue: endH,
        verticalValue: z,
      ),
    );
    // Keep the datum head and label statically anchored in world space at the
    // outer left endpoint of the level line so they never jump on pan/zoom.
    final leftAnchor = a.screen.dx <= b.screen.dx ? a.screen : b.screen;
    final headCenter = leftAnchor;
    final labelOrigin = Offset(headCenter.dx + 14.0, headCenter.dy - 18.0);
    return RenderSceneLevelOverlayEntry(
      level: level,
      lineStart: a.screen,
      lineEnd: b.screen,
      labelOrigin: labelOrigin,
      headCenter: headCenter,
      hitBounds: Rect.fromLTWH(
        headCenter.dx - 12.0,
        headCenter.dy - 18.0,
        220.0,
        36.0,
      ),
    );
  }).toList(growable: false);
}

void paintDraftLevelDatumLine({
  required Canvas canvas,
  required RenderSceneProjection projection,
  required RenderScenePoint start,
  required RenderScenePoint end,
  required ProjectUnitSettings units,
}) {
  final z = end.z;
  final pStart = projection
      .project(RenderScenePoint(x: start.x, y: start.y, z: z))
      .screen;
  final pEnd = projection
      .project(RenderScenePoint(x: end.x, y: end.y, z: z))
      .screen;
  final lineStart = Offset(
    math.min(pStart.dx, pEnd.dx) - 24.0,
    pStart.dy,
  );
  final lineEnd = Offset(
    math.max(pStart.dx, pEnd.dx) + 24.0,
    pStart.dy,
  );
  const draftColor = Color(0xFF0284C7);
  _drawLevelDashedLine(
    canvas,
    lineStart,
    lineEnd,
    Paint()
      ..color = draftColor
      ..strokeWidth = 2.4,
  );
  final headX = lineStart.dx
      .clamp(
        24.0,
        math.max(24.0, projection.canvasSize.width - 180.0),
      )
      .toDouble();
  _drawLevelDatumHead(
    canvas,
    Offset(headX, pStart.dy),
    draftColor,
    selected: true,
  );
  final label = 'Level · ${units.formatLength(z)}';
  final tp = TextPainter(
    text: TextSpan(
      text: label,
      style: const TextStyle(
        color: Color(0xFF0369A1),
        fontSize: 12,
        fontWeight: FontWeight.bold,
        backgroundColor: Color(0xEFFFFFFF),
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  tp.paint(canvas, Offset(headX + 14.0, pStart.dy - 18.0));
}

/// Draws endpoint handles and live drag preview for the selected Grid, Level,
/// or Section datum guide using unified [DatumGuideEditor] geometry.
void paintSelectedDatumGuideHandles({
  required Canvas canvas,
  required RenderSceneProjection projection,
  required RenderScene scene,
  required RenderSceneProjectionMode projectionMode,
  String? selectedDatumGuideId,
  int? selectedLevelId,
  RenderScenePoint? draftDatumStart,
  RenderScenePoint? draftDatumEnd,
  double radius = 7.0,
}) {
  void drawHandle(Offset center) {
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = const Color(0xFFFFFFFF)
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = const Color(0xFF0284C7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4,
    );
  }

  if (draftDatumStart != null && draftDatumEnd != null) {
    final pStart = projection.project(draftDatumStart).screen;
    final pEnd = projection.project(draftDatumEnd).screen;
    _drawLevelDashedLine(
      canvas,
      pStart,
      pEnd,
      Paint()
        ..color = const Color(0xFF0284C7)
        ..strokeWidth = 2.4,
    );
    drawHandle(pStart);
    drawHandle(pEnd);
    return;
  }

  final effectiveId = selectedDatumGuideId ??
      (projectionMode.isElevation && selectedLevelId != null
          ? 'level:$selectedLevelId'
          : null);
  if (effectiveId == null) return;

  final descriptor = projectionMode.planarDescriptor;
  final elevationAxis = descriptor?.horizontalAxis == RenderSceneAxis.y
      ? DatumHorizontalAxis.y
      : DatumHorizontalAxis.x;
  final guides = DatumGuideEditor.guidesForScene(
    scene,
    isPlan: projectionMode == RenderSceneProjectionMode.topDown,
    isElevation: projectionMode.isElevation,
    elevationHorizontalAxis: elevationAxis,
  );
  for (final guide in guides) {
    if (guide.id != effectiveId) continue;
    drawHandle(projection.project(guide.start).screen);
    drawHandle(projection.project(guide.end).screen);
    return;
  }
}

double _levelAnnotationMargin(
  RenderSceneBounds bounds,
  RenderScenePlanarDescriptor descriptor,
) {
  final horizontalSpan = descriptor.maxAxis(bounds, descriptor.horizontalAxis) -
      descriptor.minAxis(bounds, descriptor.horizontalAxis);
  return (horizontalSpan * 0.12).clamp(2.0, 6.0);
}

RenderSceneLevel? pickLevelOverlayAt({
  required RenderScene scene,
  required RenderSceneProjectionMode projectionMode,
  required RenderSceneProjection projection,
  required Offset localPosition,
  double tolerancePixels = 24.0,
}) {
  final overlays = buildLevelOverlayEntries(
    scene: scene,
    projectionMode: projectionMode,
    projection: projection,
  );
  RenderSceneLevel? bestLevel;
  var bestDistance = tolerancePixels;
  for (final overlay in overlays) {
    if (!overlay.hitBounds.inflate(tolerancePixels).contains(localPosition)) {
      continue;
    }
    if (projectionMode.isElevation) {
      // In elevations and sections the datum line is a visual annotation.
      // Only its label/handle area is interactive so the rest of the line
      // remains available for two-finger camera navigation.
      bestLevel = overlay.level;
      break;
    }
    final distance =
        _distanceToSegment(localPosition, overlay.lineStart, overlay.lineEnd);
    if (distance <= bestDistance) {
      bestDistance = distance;
      bestLevel = overlay.level;
    }
  }
  return bestLevel;
}

double _distanceToSegment(Offset point, Offset a, Offset b) {
  final ab = b - a;
  final abLengthSquared = ab.dx * ab.dx + ab.dy * ab.dy;
  if (abLengthSquared <= 1e-9) {
    return (point - a).distance;
  }
  final t = (((point.dx - a.dx) * ab.dx) + ((point.dy - a.dy) * ab.dy)) /
      abLengthSquared;
  final clamped = t.clamp(0.0, 1.0);
  final projection = Offset(
    a.dx + ab.dx * clamped,
    a.dy + ab.dy * clamped,
  );
  return (point - projection).distance;
}
