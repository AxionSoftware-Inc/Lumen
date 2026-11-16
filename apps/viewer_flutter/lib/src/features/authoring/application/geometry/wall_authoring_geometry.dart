import 'dart:math' as math;

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/geometry/wall_arc_geometry.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../viewer/domain/view/view_configuration.dart';
import '../scene/render_scene_editor.dart';
import 'plan_sketch_geometry.dart';

export '../../../../core/domain/geometry/wall_arc_geometry.dart'
    show WallArcGeometry;

/// Precomputed wall axes used by live snapping. Building this once per scene
/// avoids extracting endpoints and recomputing wall vectors for every pointer
/// sample during a drag.
class WallSnapSegment {
  const WallSnapSegment({
    required this.elementId,
    required this.levelId,
    required this.start,
    required this.end,
    this.thicknessMeters = 0.0,
    this.profileCorners = const <RenderScenePoint>[],
  });

  final int? elementId;
  final int? levelId;
  final RenderScenePoint start;
  final RenderScenePoint end;
  final double thicknessMeters;
  final List<RenderScenePoint> profileCorners;

  double get axisX => end.x - start.x;
  double get axisY => end.y - start.y;
  double get lengthSquared => axisX * axisX + axisY * axisY;

  /// The final plan profile corners produced by the native wall geometry. A
  /// joined wall has mitered or trimmed endpoint corners here, so the two
  /// pre-join face corners never become snap targets. A zero thickness keeps
  /// manually constructed test segments and legacy data compatible.
  Iterable<RenderScenePoint> get faceCorners sync* {
    if (profileCorners.isNotEmpty) {
      yield* profileCorners;
      return;
    }

    final length = math.sqrt(lengthSquared);
    final halfThickness = thicknessMeters.abs() * 0.5;
    if (length <= 1e-9 || halfThickness <= 1e-9) {
      yield start;
      yield end;
      return;
    }
    final offsetX = -axisY / length * halfThickness;
    final offsetY = axisX / length * halfThickness;
    yield RenderScenePoint(
      x: start.x + offsetX,
      y: start.y + offsetY,
      z: start.z,
    );
    yield RenderScenePoint(
      x: start.x - offsetX,
      y: start.y - offsetY,
      z: start.z,
    );
    yield RenderScenePoint(
      x: end.x + offsetX,
      y: end.y + offsetY,
      z: end.z,
    );
    yield RenderScenePoint(
      x: end.x - offsetX,
      y: end.y - offsetY,
      z: end.z,
    );
  }

  /// Returns the two face points at one endpoint when this segment does not
  /// yet carry the native joined profile. These are used only to construct a
  /// conservative fallback corner for two walls that meet at the same point.
  List<RenderScenePoint> endpointFaceCorners(RenderScenePoint endpoint) {
    if (profileCorners.isNotEmpty || thicknessMeters.abs() <= 1e-9) {
      return const <RenderScenePoint>[];
    }
    final length = math.sqrt(lengthSquared);
    if (length <= 1e-9) return const <RenderScenePoint>[];
    final halfThickness = thicknessMeters.abs() * 0.5;
    final offsetX = -axisY / length * halfThickness;
    final offsetY = axisX / length * halfThickness;
    return <RenderScenePoint>[
      RenderScenePoint(
        x: endpoint.x + offsetX,
        y: endpoint.y + offsetY,
        z: endpoint.z,
      ),
      RenderScenePoint(
        x: endpoint.x - offsetX,
        y: endpoint.y - offsetY,
        z: endpoint.z,
      ),
    ];
  }
}

class WallSnapIndex {
  const WallSnapIndex(this.segments);

  factory WallSnapIndex.fromScene(
    RenderScene scene, {
    int? levelId,
    int? excludeWallId,
  }) {
    final segments = <WallSnapSegment>[];
    for (final object in scene.objects) {
      if (object.kindKey != 'wall' ||
          object.elementId == excludeWallId ||
          (levelId != null && object.levelId != levelId)) {
        continue;
      }
      final start = RenderSceneEditor.wallStartPoint(object);
      final end = RenderSceneEditor.wallEndPoint(object);
      if (start == null || end == null) continue;
      final wallThickness = RenderSceneEditor.wallThickness(object);
      final profileCorners = _wallProfileCorners(object);
      final segment = WallSnapSegment(
        elementId: object.elementId,
        levelId: object.levelId,
        start: start,
        end: end,
        thicknessMeters: wallThickness != null && wallThickness.isFinite
            ? wallThickness
            : RenderSceneEditor.defaultWallThicknessMeters,
        profileCorners: profileCorners,
      );
      if (segment.lengthSquared <= 1e-9) continue;
      segments.add(segment);
    }
    return WallSnapIndex(List<WallSnapSegment>.unmodifiable(segments));
  }

  final List<WallSnapSegment> segments;
}

/// The transient angular dimension shown while a wall meets another wall.
///
/// This is presentation-neutral geometry: the viewport decides how to draw
/// the arc and label, while the authoring tools only resolve the two axes that
/// form the angle.
class WallAnglePreview {
  const WallAnglePreview({
    required this.vertex,
    required this.wallPoint,
    required this.referencePoint,
    required this.degrees,
  });

  final RenderScenePoint vertex;
  final RenderScenePoint wallPoint;
  final RenderScenePoint referencePoint;
  final double degrees;
}

List<RenderScenePoint> _wallProfileCorners(RenderSceneObject wall) {
  final nativeCorners = <RenderScenePoint>[];
  for (final edge in wall.featureEdges) {
    if (edge.role != 'silhouette') continue;
    final dx = edge.end.x - edge.start.x;
    final dy = edge.end.y - edge.start.y;
    final horizontalDistance = math.sqrt(dx * dx + dy * dy);
    if (horizontalDistance <= 1e-8 &&
        (edge.end.z - edge.start.z).abs() > 1e-8) {
      nativeCorners
          .add(RenderScenePoint(x: edge.start.x, y: edge.start.y, z: 0));
    }
  }
  if (nativeCorners.isNotEmpty) {
    return List<RenderScenePoint>.unmodifiable(nativeCorners);
  }
  final metadata = wall.metadata;
  final raw = metadata['profile_corners'] ?? metadata['profileCorners'];
  if (raw is String) {
    final corners = <RenderScenePoint>[];
    for (final token in raw.split(';')) {
      final values = token.split(',');
      if (values.length < 2) continue;
      final x = double.tryParse(values[0].trim());
      final y = double.tryParse(values[1].trim());
      if (x == null || y == null || !x.isFinite || !y.isFinite) continue;
      corners.add(RenderScenePoint(x: x, y: y, z: 0.0));
    }
    return List<RenderScenePoint>.unmodifiable(corners);
  }

  if (raw is List) {
    final corners = raw
        .map(RenderScenePoint.fromJson)
        .whereType<RenderScenePoint>()
        .toList(growable: false);
    return List<RenderScenePoint>.unmodifiable(corners);
  }
  return const <RenderScenePoint>[];
}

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
                levelId: _wallSnapLevelId(
                  scene,
                  activeLevelId: activeLevelId,
                  excludeWallId: excludeWallId,
                ),
                excludeWallId: excludeWallId,
              ));
    final candidatePoints = endpointSnap
        ? _wallEndpointCandidates(
            index,
            rawPoint,
            referenceStart: referenceStart,
            wallOrthogonalSnap: wallOrthogonalSnap,
          )
        : const <RenderScenePoint>[];
    final midpointCandidates = midpointSnap
        ? _wallMidpointCandidates(index)
        : const <RenderScenePoint>[];
    final alignmentCandidates = _wallAlignmentCandidates(
      index,
      rawPoint,
      referenceStart: referenceStart,
      wallOrthogonalSnap: wallOrthogonalSnap,
    );
    final projectedCandidates = _wallProjectionCandidates(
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

  static Iterable<RenderScenePoint> _wallMidpointCandidates(
    WallSnapIndex index,
  ) {
    final list = <RenderScenePoint>[];
    for (final seg in index.segments) {
      list.add(
        RenderScenePoint(
          x: (seg.start.x + seg.end.x) * 0.5,
          y: (seg.start.y + seg.end.y) * 0.5,
          z: (seg.start.z + seg.end.z) * 0.5,
        ),
      );
    }
    return list;
  }

  static Iterable<RenderScenePoint> _wallEndpointCandidates(
    WallSnapIndex index,
    RenderScenePoint rawPoint, {
    required RenderScenePoint? referenceStart,
    required bool wallOrthogonalSnap,
  }) sync* {
    final start = referenceStart;
    final dx = start == null ? 0.0 : rawPoint.x - start.x;
    final dy = start == null ? 0.0 : rawPoint.y - start.y;
    final dominance =
        wallOrthogonalSnap ? PlanSketchGeometry.wallOrthogonalDominance : 10.0;
    final horizontal = start != null && dx.abs() > dy.abs() * dominance;
    final vertical = start != null && dy.abs() > dx.abs() * dominance;

    for (final wall in index.segments) {
      final wallStart = wall.start;
      final wallEnd = wall.end;
      final axisX = wall.axisX;
      final axisY = wall.axisY;
      final wallLength = math.sqrt(wall.lengthSquared);
      if (wallLength <= 1e-9) continue;
      final parallelToIntent = (horizontal || vertical) &&
          ((horizontal && axisX.abs() >= axisY.abs()) ||
              (vertical && axisY.abs() >= axisX.abs()));
      for (final candidate in <RenderScenePoint>[wallStart, wallEnd]) {
        if (start != null && candidate.distanceTo(start) <= 0.08) continue;
        // A nearby parallel wall is not a continuation target. Its endpoint
        // is accepted only when it is essentially collinear with the active
        // wall, preserving true end-to-end chains without the old jump to a
        // neighbouring parallel wall.
        if (parallelToIntent) {
          final axisGap = horizontal
              ? (candidate.y - start.y).abs()
              : (candidate.x - start.x).abs();
          if (axisGap > 0.08) continue;
        }
        yield candidate;
      }
    }
  }

  /// Adds virtual alignment guides through the active wall's start point.
  ///
  /// A normal endpoint snap only works when the pointer is close to the
  /// existing endpoint in both axes. For tablet authoring that makes a
  /// distant corner useless: the user often wants the new wall's endpoint to
  /// line up with an existing corner several metres away. These projected
  /// points keep the normal touch tolerance along the wall, while allowing
  /// the perpendicular distance to be arbitrary. Diagonal wall axes also get
  /// an infinite parallel guide when the drag is already close to that angle.
  static Iterable<RenderScenePoint> _wallAlignmentCandidates(
    WallSnapIndex index,
    RenderScenePoint rawPoint, {
    required RenderScenePoint? referenceStart,
    required bool wallOrthogonalSnap,
  }) sync* {
    final start = referenceStart;
    if (start == null || !wallOrthogonalSnap) return;

    final dx = rawPoint.x - start.x;
    final dy = rawPoint.y - start.y;
    const dominance = PlanSketchGeometry.wallOrthogonalDominance;
    final horizontal = dx.abs() > dy.abs() * dominance;
    final vertical = dy.abs() > dx.abs() * dominance;

    if (horizontal || vertical) {
      for (final wall in index.segments) {
        for (final corner in <RenderScenePoint>[wall.start, wall.end]) {
          yield horizontal
              ? RenderScenePoint(x: corner.x, y: start.y, z: rawPoint.z)
              : RenderScenePoint(x: start.x, y: corner.y, z: rawPoint.z);
        }
      }
      return;
    }

    final rawLength = math.sqrt(dx * dx + dy * dy);
    if (rawLength <= 1e-9) return;
    for (final wall in index.segments) {
      final wallLength = math.sqrt(wall.lengthSquared);
      if (wallLength <= 1e-9) continue;
      final ux = wall.axisX / wallLength;
      final uy = wall.axisY / wallLength;
      final direction = dx * ux + dy * uy >= 0 ? 1.0 : -1.0;
      final orientedX = ux * direction;
      final orientedY = uy * direction;
      final along = dx * orientedX + dy * orientedY;
      if (along <= 0) continue;
      final projection = RenderScenePoint(
        x: start.x + orientedX * along,
        y: start.y + orientedY * along,
        z: rawPoint.z,
      );
      if (projection.distanceTo(rawPoint) <=
          PlanSketchGeometry.defaultEndpointToleranceMeters) {
        yield projection;
      }
    }
  }

  static Iterable<RenderScenePoint> _wallProjectionCandidates(
    WallSnapIndex index,
    RenderScenePoint point, {
    required RenderScenePoint? referenceStart,
    required bool wallOrthogonalSnap,
  }) sync* {
    final start = referenceStart;
    final dx = start == null ? 0.0 : point.x - start.x;
    final dy = start == null ? 0.0 : point.y - start.y;
    final dominance =
        wallOrthogonalSnap ? PlanSketchGeometry.wallOrthogonalDominance : 10.0;
    final horizontal = start != null && dx.abs() > dy.abs() * dominance;
    final vertical = start != null && dy.abs() > dx.abs() * dominance;

    for (final wall in index.segments) {
      final wallStart = wall.start;
      final axisX = wall.axisX;
      final axisY = wall.axisY;
      final lengthSquared = wall.lengthSquared;
      if (lengthSquared <= 1e-9) continue;
      final parallelToIntent = (horizontal || vertical) &&
          ((horizontal && axisX.abs() >= axisY.abs()) ||
              (vertical && axisY.abs() >= axisX.abs()));
      // Projection onto another parallel wall is the ambiguous case. A
      // perpendicular wall projection remains useful for a T-junction.
      if (parallelToIntent) continue;
      final t =
          (((point.x - wallStart.x) * axisX + (point.y - wallStart.y) * axisY) /
                  lengthSquared)
              .clamp(0.0, 1.0);
      final projection = RenderScenePoint(
        x: wallStart.x + axisX * t,
        y: wallStart.y + axisY * t,
        z: point.z,
      );
      if (projection.distanceTo(point) <= 0.35) yield projection;
    }
  }

  static Iterable<RenderScenePoint> wallSnapCandidates(
    RenderScene scene,
    RenderScenePoint point, {
    int? excludeWallId,
    int? levelId,
    double toleranceMeters = 0.35,
    WallSnapIndex? snapIndex,
  }) sync* {
    final index = snapIndex ??
        WallSnapIndex.fromScene(
          scene,
          levelId: levelId,
          excludeWallId: excludeWallId,
        );
    for (final wall in index.segments) {
      final start = wall.start;
      final end = wall.end;
      final axis = end - start;
      final lengthSquared = axis.x * axis.x + axis.y * axis.y;
      if (lengthSquared <= 1e-9) continue;
      final t = (((point.x - start.x) * axis.x + (point.y - start.y) * axis.y) /
              lengthSquared)
          .clamp(0.0, 1.0);
      final projection = RenderScenePoint(
        x: start.x + axis.x * t,
        y: start.y + axis.y * t,
        z: point.z,
      );
      if (projection.distanceTo(point) <= toleranceMeters) {
        yield projection;
      }
    }
  }

  /// Snaps a floor/ceiling/roof boundary point to a wall face corner.
  ///
  /// Only the four plan corners created from the wall thickness are accepted:
  /// the two inner and two outer corners. The wall centre line and arbitrary
  /// points along the wall are deliberately excluded, so a touch cannot pull
  /// a boundary vertex to an unintended location on the wall body.
  static RenderScenePoint? snapBoundaryPointToWalls(
    RenderScenePoint point, {
    required WallSnapIndex snapIndex,
    double cornerToleranceMeters = 0.60,
  }) {
    if (!point.isFinite || snapIndex.segments.isEmpty) return null;

    final candidates = <RenderScenePoint>[];
    for (final wall in snapIndex.segments) {
      candidates.addAll(wall.faceCorners);
    }

    // Before the native scene has emitted profile_corners, combine the two
    // face offsets at a shared endpoint. This gives the expected outer plan
    // corner for an L/T authoring gesture without treating wall bodies as
    // snap targets. Once native profile corners exist, they remain the sole
    // authority and no fallback is synthesized for that wall pair.
    for (var firstIndex = 0;
        firstIndex < snapIndex.segments.length;
        firstIndex += 1) {
      final first = snapIndex.segments[firstIndex];
      if (first.profileCorners.isNotEmpty) continue;
      for (var secondIndex = firstIndex + 1;
          secondIndex < snapIndex.segments.length;
          secondIndex += 1) {
        final second = snapIndex.segments[secondIndex];
        if (second.profileCorners.isNotEmpty) continue;
        for (final firstEndpoint in <RenderScenePoint>[
          first.start,
          first.end
        ]) {
          for (final secondEndpoint in <RenderScenePoint>[
            second.start,
            second.end
          ]) {
            if (PlanSketchGeometry.planDistance(firstEndpoint, secondEndpoint) >
                1e-6) {
              continue;
            }
            final joint = RenderScenePoint(
              x: (firstEndpoint.x + secondEndpoint.x) * 0.5,
              y: (firstEndpoint.y + secondEndpoint.y) * 0.5,
              z: firstEndpoint.z,
            );
            final firstFaces = first.endpointFaceCorners(firstEndpoint);
            final secondFaces = second.endpointFaceCorners(secondEndpoint);
            for (final firstFace in firstFaces) {
              for (final secondFace in secondFaces) {
                candidates.add(
                  RenderScenePoint(
                    x: joint.x +
                        (firstFace.x - joint.x) +
                        (secondFace.x - joint.x),
                    y: joint.y +
                        (firstFace.y - joint.y) +
                        (secondFace.y - joint.y),
                    z: joint.z,
                  ),
                );
              }
            }
          }
        }
      }
    }

    RenderScenePoint? nearestCorner;
    var nearestCornerDistance = cornerToleranceMeters;
    for (final corner in candidates) {
      final distance = PlanSketchGeometry.planDistance(point, corner);
      final isCloser = distance < nearestCornerDistance - 1e-9;
      final isTie = (distance - nearestCornerDistance).abs() <= 1e-9;
      final isBetterTie = isTie &&
          nearestCorner != null &&
          (point.y - corner.y).abs() < (point.y - nearestCorner.y).abs();
      if (isCloser || isBetterTie) {
        nearestCornerDistance = distance;
        nearestCorner = corner;
      }
    }
    if (nearestCorner != null) {
      return RenderScenePoint(
        x: nearestCorner.x,
        y: nearestCorner.y,
        z: point.z,
      );
    }
    return null;
  }

  static RenderScenePoint snapMovedWallPoint(
    RenderScene scene,
    RenderSceneObject wall,
    RenderScenePoint point,
    RenderScenePoint originalPoint, {
    double toleranceMeters = 0.45,
    bool snapToGrid = true,
    WallSnapIndex? snapIndex,
  }) {
    final index = snapIndex ??
        WallSnapIndex.fromScene(
          scene,
          levelId: wall.levelId,
          excludeWallId: wall.elementId,
        );
    final endpointCandidates = <RenderScenePoint>[];
    for (final segment in index.segments) {
      endpointCandidates
        ..add(segment.start)
        ..add(segment.end);
    }
    final projectionCandidates = <RenderScenePoint>[
      ...wallSnapCandidates(
        scene,
        point,
        excludeWallId: wall.elementId,
        levelId: wall.levelId,
        snapIndex: snapIndex,
      ),
    ];
    final draggingAwayFromOrigin = point.distanceTo(originalPoint) > 0.15;

    // Prioritize clean corner endpoints over interior line projections.
    // This prevents a wall endpoint from snapping onto the interior side of
    // an adjoining wall (causing crooked, lifted T-joins instead of 90-degree corners).
    RenderScenePoint? bestEndpoint;
    var bestEndpointDistance = toleranceMeters;
    for (final candidate in endpointCandidates) {
      if (draggingAwayFromOrigin && candidate.distanceTo(originalPoint) <= 0.15) {
        continue;
      }
      final distance = candidate.distanceTo(point);
      if (distance < bestEndpointDistance) {
        bestEndpointDistance = distance;
        bestEndpoint = candidate;
      }
    }
    if (bestEndpoint != null) {
      return RenderScenePoint(
        x: bestEndpoint.x,
        y: bestEndpoint.y,
        z: originalPoint.z,
      );
    }

    var bestPoint = snapPoint(point, enabled: snapToGrid);
    var bestDistance = toleranceMeters;
    for (final candidate in projectionCandidates) {
      if (draggingAwayFromOrigin && candidate.distanceTo(originalPoint) <= 0.08) {
        continue;
      }
      final distance = candidate.distanceTo(point);
      if (distance < bestDistance) {
        bestDistance = distance;
        bestPoint = candidate;
      }
    }
    return RenderScenePoint(
      x: bestPoint.x,
      y: bestPoint.y,
      z: originalPoint.z,
    );
  }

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
      if (currentLength <= minAttachedLengthMeters) continue;

      final dot = delta.x * currentVx + delta.y * currentVy;
      if (dot < -1e-6) {
        final unitVx = currentVx / currentLength;
        final unitVy = currentVy / currentLength;
        final shrinkWithFullDelta = -(delta.x * unitVx + delta.y * unitVy);
        final maxAllowedShrink = currentLength - minAttachedLengthMeters;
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

  static int? _wallSnapLevelId(
    RenderScene? scene, {
    required int? activeLevelId,
    int? excludeWallId,
  }) {
    if (scene != null && excludeWallId != null) {
      for (final object in scene.objects) {
        if (object.kindKey == 'wall' && object.elementId == excludeWallId) {
          return object.levelId ?? activeLevelId;
        }
      }
    }
    return activeLevelId;
  }
}
