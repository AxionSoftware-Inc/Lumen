import 'dart:math' as math;

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/geometry/wall_arc_geometry.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../viewer/domain/view/view_configuration.dart';
import '../scene/render_scene_editor.dart';
import 'plan_sketch_geometry.dart';

export '../../../../core/domain/geometry/wall_arc_geometry.dart'
    show WallArcGeometry;

part 'wall_snap_geometry.dart';

/// Pure wall authoring geometry shared by wall draw and wall edit tools.
final class WallAuthoringGeometry {
  const WallAuthoringGeometry._();

  /// Finger wall authoring snaps to a decimetre grid. When grid snap is off,
  /// the freehand result is still quantized to 10 mm so touch noise cannot
  /// create values such as 5532 mm; intentional 5530 mm remains possible.
  static const double wallGridStepMeters = 0.10;
  static const double wallFreehandPrecisionMeters = 0.01;

  /// Finds the nearest wall junction for a transient wall axis and returns
  /// its included plan angle. The selected wall is excluded during endpoint
  /// editing so its old axis cannot be mistaken for the neighbouring wall.
  static WallAnglePreview? findDraftAngle({
    required RenderScene scene,
    required RenderScenePoint start,
    required RenderScenePoint end,
    int? excludeWallId,
    int? levelId,
    double toleranceMeters = 0.30,
  }) {
    if (start.distanceTo(end) <= 1e-6) return null;

    final vertices = <({
      RenderScenePoint vertex,
      RenderScenePoint wallPoint,
    })>[
      (vertex: start, wallPoint: end),
      (vertex: end, wallPoint: start),
    ];
    WallAnglePreview? best;
    var bestDistance = double.infinity;

    for (final object in scene.objects) {
      if (object.kindKey != 'wall' || object.elementId == excludeWallId) {
        continue;
      }
      if (levelId != null &&
          object.levelId != null &&
          object.levelId != levelId) {
        continue;
      }
      final otherStart = RenderSceneEditor.wallStartPoint(object);
      final otherEnd = RenderSceneEditor.wallEndPoint(object);
      if (otherStart == null || otherEnd == null) continue;
      if (otherStart.distanceTo(otherEnd) <= 1e-6) continue;

      for (final candidate in vertices) {
        final startDistance = candidate.vertex.distanceTo(otherStart);
        final endDistance = candidate.vertex.distanceTo(otherEnd);
        final joinsAtStart = startDistance <= toleranceMeters;
        final joinsAtEnd = endDistance <= toleranceMeters;
        if (!joinsAtStart && !joinsAtEnd) continue;

        final distance = math.min(startDistance, endDistance);
        if (distance >= bestDistance) continue;
        final referencePoint = joinsAtStart ? otherEnd : otherStart;
        final degrees = _includedPlanAngle(
          vertex: candidate.vertex,
          firstPoint: candidate.wallPoint,
          secondPoint: referencePoint,
        );
        // A straight continuation has no useful bend dimension. Keep a small
        // dead-band so jitter around 180 degrees does not make the label
        // appear/disappear during a drag.
        if (degrees <= 2.0 || degrees >= 178.0) continue;
        bestDistance = distance;
        best = WallAnglePreview(
          vertex: candidate.vertex,
          wallPoint: candidate.wallPoint,
          referencePoint: referencePoint,
          degrees: degrees,
        );
      }
    }
    return best;
  }

  static double _includedPlanAngle({
    required RenderScenePoint vertex,
    required RenderScenePoint firstPoint,
    required RenderScenePoint secondPoint,
  }) {
    final firstX = firstPoint.x - vertex.x;
    final firstY = firstPoint.y - vertex.y;
    final secondX = secondPoint.x - vertex.x;
    final secondY = secondPoint.y - vertex.y;
    final firstLength = math.sqrt(firstX * firstX + firstY * firstY);
    final secondLength = math.sqrt(secondX * secondX + secondY * secondY);
    if (firstLength <= 1e-9 || secondLength <= 1e-9) return 0.0;
    final cosine =
        ((firstX * secondX + firstY * secondY) / (firstLength * secondLength))
            .clamp(-1.0, 1.0);
    return math.acos(cosine) * 180.0 / math.pi;
  }

  static RenderScenePoint snapPoint(
    RenderScenePoint point, {
    bool enabled = true,
    double stepMeters = 0.25,
  }) {
    if (!enabled || stepMeters <= 0) return point;
    return PlanSketchGeometry.snapToGrid(point, stepMeters: stepMeters);
  }

  /// Returns the four corners for a two-corner wall rectangle.
  ///
  /// The result is ordered around the perimeter and uses the first point's
  /// elevation. Returning null for a near-line rectangle keeps the UI from
  /// sending zero-length segments to the mutation service.
  static List<RenderScenePoint>? rectangleCorners(
    RenderScenePoint first,
    RenderScenePoint second, {
    double minimumSpanMeters = 0.1,
  }) {
    final minX = math.min(first.x, second.x);
    final maxX = math.max(first.x, second.x);
    final minY = math.min(first.y, second.y);
    final maxY = math.max(first.y, second.y);
    if ((maxX - minX).abs() < minimumSpanMeters ||
        (maxY - minY).abs() < minimumSpanMeters) {
      return null;
    }
    return <RenderScenePoint>[
      RenderScenePoint(x: minX, y: minY, z: first.z),
      RenderScenePoint(x: maxX, y: minY, z: first.z),
      RenderScenePoint(x: maxX, y: maxY, z: first.z),
      RenderScenePoint(x: minX, y: maxY, z: first.z),
    ];
  }

  /// Creates one semantic circular wall from the Revit-style three-point
  /// gesture: first endpoint, second endpoint, then a point on the desired
  /// bend/radius side.  The returned sample points are preview tessellation
  /// only; the native model receives the center/radius/sweep definition.
  static WallArcGeometry? arcFromThreePoints({
    required RenderScenePoint first,
    required RenderScenePoint second,
    required RenderScenePoint bend,
    double minimumRadiusMeters = 0.25,
    double minimumSweepRadians = math.pi / 36.0,
  }) {
    if (!first.isFinite || !second.isFinite || !bend.isFinite) return null;
    final determinant = 2.0 *
        (first.x * (second.y - bend.y) +
            second.x * (bend.y - first.y) +
            bend.x * (first.y - second.y));
    if (determinant.abs() < 1e-8) return null;

    final firstSquared = first.x * first.x + first.y * first.y;
    final secondSquared = second.x * second.x + second.y * second.y;
    final bendSquared = bend.x * bend.x + bend.y * bend.y;
    final center = RenderScenePoint(
      x: (firstSquared * (second.y - bend.y) +
              secondSquared * (bend.y - first.y) +
              bendSquared * (first.y - second.y)) /
          determinant,
      y: (firstSquared * (bend.x - second.x) +
              secondSquared * (first.x - bend.x) +
              bendSquared * (second.x - first.x)) /
          determinant,
      z: first.z,
    );
    final radius = center.distanceTo(first);
    if (!center.isFinite || !radius.isFinite || radius < minimumRadiusMeters) {
      return null;
    }

    double positiveAngle(double value) {
      var normalized = value % (math.pi * 2.0);
      if (normalized < 0.0) normalized += math.pi * 2.0;
      return normalized;
    }

    final startAngle = math.atan2(first.y - center.y, first.x - center.x);
    final endAngle = math.atan2(second.y - center.y, second.x - center.x);
    final bendAngle = math.atan2(bend.y - center.y, bend.x - center.x);
    final counterClockwiseEnd = positiveAngle(endAngle - startAngle);
    final counterClockwiseBend = positiveAngle(bendAngle - startAngle);
    final sweep = counterClockwiseBend <= counterClockwiseEnd + 1e-7
        ? counterClockwiseEnd
        : counterClockwiseEnd - (math.pi * 2.0);
    if (sweep.abs() < minimumSweepRadians ||
        sweep.abs() > math.pi * 2.0 - 1e-7) {
      return null;
    }

    final segmentCount = math.max(
      8,
      math.min(96, (sweep.abs() * radius / 0.18).ceil()),
    );
    final points = <RenderScenePoint>[
      for (var index = 0; index <= segmentCount; index += 1)
        RenderScenePoint(
          x: center.x +
              radius * math.cos(startAngle + sweep * index / segmentCount),
          y: center.y +
              radius * math.sin(startAngle + sweep * index / segmentCount),
          z: first.z,
        ),
    ];
    points[0] = first;
    points[points.length - 1] = second;
    return WallArcGeometry(
      center: center,
      start: first,
      end: second,
      radiusMeters: radius,
      sweepRadians: sweep,
      points: List<RenderScenePoint>.unmodifiable(points),
    );
  }

  /// Legacy center/start/end helper retained for old project previews. New
  /// wall authoring uses [arcFromThreePoints] so the bend is explicitly the
  /// third gesture point and never expands into model segments.
  static WallArcGeometry? arcFromCenter({
    required RenderScenePoint center,
    required RenderScenePoint start,
    required RenderScenePoint end,
    double minimumRadiusMeters = 0.25,
    double minimumSweepRadians = math.pi / 36.0,
  }) {
    final startRadius = center.distanceTo(start);
    final endRadius = center.distanceTo(end);
    if (!center.isFinite ||
        !start.isFinite ||
        !end.isFinite ||
        !startRadius.isFinite ||
        !endRadius.isFinite ||
        startRadius < minimumRadiusMeters ||
        endRadius < minimumRadiusMeters) {
      return null;
    }

    final startAngle = math.atan2(start.y - center.y, start.x - center.x);
    final endAngle = math.atan2(end.y - center.y, end.x - center.x);
    var sweep = endAngle - startAngle;
    while (sweep > math.pi) {
      sweep -= math.pi * 2.0;
    }
    while (sweep < -math.pi) {
      sweep += math.pi * 2.0;
    }
    if (sweep.abs() < minimumSweepRadians) return null;

    // Keep the authoring footprint light enough for a tablet while holding a
    // visibly round contour. Chord length is capped around 35 cm and no arc
    // can create more than 24 ordinary wall elements.
    final segmentCount = math.max(
      4,
      math.min(24, (sweep.abs() * startRadius / 0.35).ceil()),
    );
    final points = <RenderScenePoint>[
      for (var index = 0; index <= segmentCount; index += 1)
        RenderScenePoint(
          x: center.x +
              startRadius * math.cos(startAngle + sweep * index / segmentCount),
          y: center.y +
              startRadius * math.sin(startAngle + sweep * index / segmentCount),
          z: start.z,
        ),
    ];
    // Preserve the exact user-selected endpoints. This makes an arc that is
    // chained to an existing wall join at the same snapped point while the
    // intermediate points remain on the defined circle.
    points[0] = start;
    points[points.length - 1] = end;
    return WallArcGeometry(
      center: center,
      start: start,
      end: end,
      radiusMeters: startRadius,
      sweepRadians: sweep,
      points: List<RenderScenePoint>.unmodifiable(points),
    );
  }

  static RenderScenePoint resolveLineEndpoint({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
    required RenderScene? scene,
    required int? activeLevelId,
    required bool snapToGrid,
    required RenderSceneProjectionMode projectionMode,
    required bool useOrthogonalSnap,
    required bool wallOrthogonalSnap,
    int? excludeWallId,
    WallSnapIndex? snapIndex,
    double? gridStepMeters,
    double? snapToleranceMeters,
    bool endpointSnap = true,
    bool midpointSnap = true,
  }) {
    final index = snapIndex ??
        (scene == null
            ? const WallSnapIndex(<WallSnapSegment>[])
            : WallSnapIndex.fromScene(
                scene,
                levelId: WallSnapGeometry.wallSnapLevelId(
                  scene,
                  activeLevelId: activeLevelId,
                  excludeWallId: excludeWallId,
                ),
                excludeWallId: excludeWallId,
              ));
    final candidatePoints = endpointSnap
        ? WallSnapGeometry.wallEndpointCandidates(
            index,
            rawPoint,
            referenceStart: referenceStart,
            wallOrthogonalSnap: wallOrthogonalSnap,
          )
        : const <RenderScenePoint>[];
    final midpointCandidates = midpointSnap
        ? WallSnapGeometry.wallMidpointCandidates(index)
        : const <RenderScenePoint>[];
    final alignmentCandidates = WallSnapGeometry.wallAlignmentCandidates(
      index,
      rawPoint,
      referenceStart: referenceStart,
      wallOrthogonalSnap: wallOrthogonalSnap,
    );
    final projectedCandidates = WallSnapGeometry.wallProjectionCandidates(
      index,
      rawPoint,
      referenceStart: referenceStart,
      wallOrthogonalSnap: wallOrthogonalSnap,
    );
    final resolved = PlanSketchGeometry.resolveLineEndpoint(
      rawPoint: rawPoint,
      referenceStart: referenceStart,
      candidatePoints: <RenderScenePoint>[
        ...candidatePoints,
        ...midpointCandidates,
        ...alignmentCandidates,
        ...projectedCandidates,
      ],
      useGridSnap: snapToGrid,
      gridStepMeters: gridStepMeters ??
          (wallOrthogonalSnap
              ? wallGridStepMeters
              : PlanSketchGeometry.defaultGridStepMeters),
      endpointToleranceMeters: snapToleranceMeters ??
          PlanSketchGeometry.defaultEndpointToleranceMeters,
      lockElevationAxis: projectionMode.isElevationProjection,
      snapVertical: projectionMode.isElevationProjection,
      orthogonalDominance: useOrthogonalSnap && wallOrthogonalSnap
          ? PlanSketchGeometry.wallOrthogonalDominance
          : null,
    );
    if (wallOrthogonalSnap && !snapToGrid && referenceStart != null) {
      return _quantizeFreehandLength(resolved, referenceStart);
    }
    return resolved;
  }

  static Iterable<RenderScenePoint> wallSnapCandidates(
    RenderScene scene,
    RenderScenePoint point, {
    int? excludeWallId,
    int? levelId,
    double toleranceMeters = 0.35,
    WallSnapIndex? snapIndex,
  }) =>
      WallSnapGeometry.wallSnapCandidates(
        scene,
        point,
        excludeWallId: excludeWallId,
        levelId: levelId,
        toleranceMeters: toleranceMeters,
        snapIndex: snapIndex,
      );

  static RenderScenePoint? snapBoundaryPointToWalls(
    RenderScenePoint point, {
    required WallSnapIndex snapIndex,
    double cornerToleranceMeters = 0.60,
  }) =>
      WallSnapGeometry.snapBoundaryPointToWalls(
        point,
        snapIndex: snapIndex,
        cornerToleranceMeters: cornerToleranceMeters,
      );

  static RenderScenePoint snapMovedWallPoint(
    RenderScene scene,
    RenderSceneObject wall,
    RenderScenePoint point,
    RenderScenePoint originalPoint, {
    double toleranceMeters = 0.45,
    bool snapToGrid = true,
    WallSnapIndex? snapIndex,
  }) =>
      WallSnapGeometry.snapMovedWallPoint(
        scene,
        wall,
        point,
        originalPoint,
        toleranceMeters: toleranceMeters,
        snapToGrid: snapToGrid,
        snapIndex: snapIndex,
      );
  static RenderScenePoint projectToWallNormal(
    RenderScenePoint point, {
    required RenderScenePoint anchor,
    required RenderScenePoint start,
    required RenderScenePoint end,
  }) {
    final axis = end - start;
    final lengthSquared = axis.x * axis.x + axis.y * axis.y;
    if (lengthSquared <= 1e-9) {
      return RenderScenePoint(x: anchor.x, y: anchor.y, z: point.z);
    }
    final normal = RenderScenePoint(x: -axis.y, y: axis.x, z: 0);
    final fromAnchor = point - anchor;
    final t =
        (fromAnchor.x * normal.x + fromAnchor.y * normal.y) / lengthSquared;
    return RenderScenePoint(
      x: anchor.x + normal.x * t,
      y: anchor.y + normal.y * t,
      z: point.z,
    );
  }

  /// Clamps the translation delta so that immediately attached perpendicular
  /// walls do not collapse or invert when moving a wall fast or far.
  static RenderScenePoint clampWallTranslationDelta({
    required RenderScene scene,
    required RenderSceneObject wall,
    required RenderScenePoint originalStart,
    required RenderScenePoint originalEnd,
    required RenderScenePoint delta,
    double minAttachedLengthMeters = 0.25,
    double toleranceMeters = 0.35,
  }) {
    final deltaLengthSquared = delta.x * delta.x + delta.y * delta.y;
    if (deltaLengthSquared <= 1e-9) return delta;

    var allowedScale = 1.0;
    for (final other in scene.objects) {
      if (other.kindKey != 'wall' ||
          other.elementId == null ||
          other.elementId == wall.elementId) {
        continue;
      }
      final otherStart = RenderSceneEditor.wallStartPoint(other);
      final otherEnd = RenderSceneEditor.wallEndPoint(other);
      if (otherStart == null || otherEnd == null) continue;

      RenderScenePoint? attachedPoint;
      RenderScenePoint? fixedPoint;

      final startNearStart =
          (otherStart.x - originalStart.x).abs() <= toleranceMeters &&
              (otherStart.y - originalStart.y).abs() <= toleranceMeters;
      final startNearEnd =
          (otherStart.x - originalEnd.x).abs() <= toleranceMeters &&
              (otherStart.y - originalEnd.y).abs() <= toleranceMeters;
      final endNearStart =
          (otherEnd.x - originalStart.x).abs() <= toleranceMeters &&
              (otherEnd.y - originalStart.y).abs() <= toleranceMeters;
      final endNearEnd =
          (otherEnd.x - originalEnd.x).abs() <= toleranceMeters &&
              (otherEnd.y - originalEnd.y).abs() <= toleranceMeters;

      if (startNearStart || startNearEnd) {
        attachedPoint = otherStart;
        fixedPoint = otherEnd;
      } else if (endNearStart || endNearEnd) {
        attachedPoint = otherEnd;
        fixedPoint = otherStart;
      }

      if (attachedPoint == null || fixedPoint == null) continue;

      final currentVx = attachedPoint.x - fixedPoint.x;
      final currentVy = attachedPoint.y - fixedPoint.y;
      final currentLength = math.sqrt(currentVx * currentVx + currentVy * currentVy);
      
      // Ensure the wall is not shrunk past any hosted doors/windows
      var effectiveMinLength = minAttachedLengthMeters;
      final otherIdStr = '${other.elementId}';
      for (final obj in scene.objects) {
        if (obj.kindKey != 'door' && obj.kindKey != 'window') continue;
        final hostId = '${obj.metadata['host_wall_id'] ?? obj.metadata['hostWallId'] ?? ''}';
        if (hostId != otherIdStr) continue;
        final offset = double.tryParse('${obj.metadata['offset_meters'] ?? ''}') ?? 0.0;
        final width = double.tryParse('${obj.metadata['width_meters'] ?? ''}') ?? 0.9;
        final halfWidth = width * 0.5;
        if (fixedPoint == otherStart) {
          effectiveMinLength = math.max(effectiveMinLength, offset + halfWidth + 0.05);
        } else {
          effectiveMinLength = math.max(effectiveMinLength, (currentLength - offset) + halfWidth + 0.05);
        }
      }

      if (currentLength <= effectiveMinLength) continue;

      final dot = delta.x * currentVx + delta.y * currentVy;
      if (dot < -1e-6) {
        final unitVx = currentVx / currentLength;
        final unitVy = currentVy / currentLength;
        final shrinkWithFullDelta = -(delta.x * unitVx + delta.y * unitVy);
        final maxAllowedShrink = currentLength - effectiveMinLength;
        if (shrinkWithFullDelta > maxAllowedShrink && shrinkWithFullDelta > 1e-6) {
          final scaleForWall = maxAllowedShrink / shrinkWithFullDelta;
          if (scaleForWall < allowedScale) {
            allowedScale = math.max(0.0, scaleForWall);
          }
        }
      }
    }

    if (allowedScale < 1.0) {
      return RenderScenePoint(
        x: delta.x * allowedScale,
        y: delta.y * allowedScale,
        z: delta.z,
      );
    }
    return delta;
  }

  static double snapDouble(
    double value, {
    bool enabled = true,
    double step = 0.25,
  }) {
    if (!enabled || step <= 0) return value;
    return (value / step).roundToDouble() * step;
  }

  static String formatWallLengthMeters(
    double lengthMeters, {
    ProjectUnitSettings units = const ProjectUnitSettings.defaults(),
  }) {
    if (!lengthMeters.isFinite || lengthMeters < 0) {
      return units.formatLength(0);
    }
    final millimeters =
        (lengthMeters * 1000.0 / (wallFreehandPrecisionMeters * 1000.0))
                .round() *
            (wallFreehandPrecisionMeters * 1000.0).round();
    final meters = millimeters / 1000.0;
    return units.formatLength(meters);
  }

  static RenderScenePoint _quantizeFreehandLength(
    RenderScenePoint point,
    RenderScenePoint start,
  ) {
    final dx = point.x - start.x;
    final dy = point.y - start.y;
    final length = math.sqrt(dx * dx + dy * dy);
    if (length <= 1e-9) return point;
    const step = wallFreehandPrecisionMeters;
    final quantizedLength = (length / step).roundToDouble() * step;
    final scale = quantizedLength / length;
    return RenderScenePoint(
      x: start.x + dx * scale,
      y: start.y + dy * scale,
      z: point.z,
    );
  }
}
