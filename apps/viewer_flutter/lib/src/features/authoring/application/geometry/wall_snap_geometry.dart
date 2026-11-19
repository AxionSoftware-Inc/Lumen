part of 'wall_authoring_geometry.dart';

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



/// Pure wall snapping candidates and projection algorithms.
abstract final class WallSnapGeometry {
  const WallSnapGeometry._();

  static Iterable<RenderScenePoint> wallMidpointCandidates(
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

  static Iterable<RenderScenePoint> wallEndpointCandidates(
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
  static Iterable<RenderScenePoint> wallAlignmentCandidates(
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

  static Iterable<RenderScenePoint> wallProjectionCandidates(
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

    var bestPoint = WallAuthoringGeometry.snapPoint(point, enabled: snapToGrid);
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



  static int? wallSnapLevelId(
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
