import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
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
final class RenderSceneLevelOverlayPainter extends CustomPainter {
  const RenderSceneLevelOverlayPainter({
    required this.scene,
    required this.projectionMode,
    required this.orbitProjectionStyle,
    required this.planCamera,
    required this.camera,
    required this.selectedLevelId,
    this.padding = 48.0,
    this.units = const ProjectUnitSettings.defaults(),
  });

  final RenderScene scene;
  final RenderSceneProjectionMode projectionMode;
  final RenderSceneOrbitProjectionStyle orbitProjectionStyle;
  final RenderScenePlanCameraState planCamera;
  final RenderSceneCameraState camera;
  final int? selectedLevelId;
  final double padding;
  final ProjectUnitSettings units;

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
  if (!projectionMode.showLevelsOverlay && !projectionMode.is3D) {
    return const <RenderSceneLevelOverlayEntry>[];
  }

  final bounds = scene.bounds;
  if (projectionMode.is3D) {
    return scene.levels.map((level) {
      final a = projection.project(RenderScenePoint(
        x: bounds.min.x - 1.0,
        y: bounds.min.y - 1.0,
        z: level.elevationMeters,
      ));
      final b = projection.project(RenderScenePoint(
        x: bounds.max.x + 1.0,
        y: bounds.min.y - 1.0,
        z: level.elevationMeters,
      ));
      return RenderSceneLevelOverlayEntry(
        level: level,
        lineStart: a.screen,
        lineEnd: b.screen,
        labelOrigin: a.screen + const Offset(6, -18),
        headCenter: a.screen,
        hitBounds: Rect.fromPoints(a.screen, b.screen).inflate(12),
      );
    }).toList(growable: false);
  }
  if (descriptor == null || !descriptor.isElevation) {
    return const <RenderSceneLevelOverlayEntry>[];
  }
  final horizontalMin = descriptor.minAxis(bounds, descriptor.horizontalAxis) -
      _levelAnnotationMargin(bounds, descriptor);
  final horizontalMax = descriptor.maxAxis(bounds, descriptor.horizontalAxis) +
      _levelAnnotationMargin(bounds, descriptor);

  return scene.levels.map((level) {
    final z = level.elevationMeters;
    final a = projection.project(
      descriptor.pointOnPlane(
        bounds: bounds,
        horizontalValue: horizontalMin,
        verticalValue: z,
      ),
    );
    final b = projection.project(
      descriptor.pointOnPlane(
        bounds: bounds,
        horizontalValue: horizontalMax,
        verticalValue: z,
      ),
    );
    // Prefer the screen-left side, but keep the label visible when the datum
    // endpoint is already close to the viewport edge. The opposite side can
    // be covered by the Project Browser in wide section/elevation layouts.
    final labelEndpoint = a.screen.dx <= b.screen.dx ? a.screen : b.screen;
    final onLeft = labelEndpoint.dx >= 180;
    final headCenter = onLeft
        ? labelEndpoint + const Offset(-12, 0)
        : labelEndpoint + const Offset(12, 0);
    final labelOrigin = onLeft
        ? labelEndpoint + const Offset(-182, -18)
        : labelEndpoint + const Offset(28, -18);
    return RenderSceneLevelOverlayEntry(
      level: level,
      lineStart: a.screen,
      lineEnd: b.screen,
      labelOrigin: labelOrigin,
      headCenter: headCenter,
      hitBounds: Rect.fromLTWH(
        onLeft ? labelEndpoint.dx - 192 : labelEndpoint.dx - 4,
        labelEndpoint.dy - 18,
        224,
        36,
      ),
    );
  }).toList(growable: false);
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
