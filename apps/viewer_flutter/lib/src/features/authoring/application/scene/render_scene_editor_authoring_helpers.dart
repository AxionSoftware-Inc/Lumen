part of 'render_scene_editor.dart';

void _shiftObjectZInPlace(Map<String, Object?> object, double delta) {
  if (delta.abs() <= 1e-9) {
    return;
  }
  final bounds = _boundsFromMap(object);
  if (bounds != null && bounds.isFinite) {
    object['bounds'] = RenderSceneBounds.normalized(
      min: RenderScenePoint(
        x: bounds.min.x,
        y: bounds.min.y,
        z: bounds.min.z + delta,
      ),
      max: RenderScenePoint(
        x: bounds.max.x,
        y: bounds.max.y,
        z: bounds.max.z + delta,
      ),
    ).toJson();
  }

  final mesh = object['mesh'];
  if (mesh is Map) {
    final rawPositions = mesh['positions'];
    if (rawPositions is List) {
      mesh['positions'] = rawPositions
          .map(
            (entry) => RenderScenePoint.fromJson(entry),
          )
          .whereType<RenderScenePoint>()
          .map(
            (point) => RenderScenePoint(
              x: point.x,
              y: point.y,
              z: point.z + delta,
            ).toJson(),
          )
          .toList(growable: false);
    }
  }
}

List<int> _blockingWallsVertical(
  List<_WallEntry> walls,
  double x,
  double y0,
  double y1,
) {
  final ids = <int>[];
  for (final wall in walls) {
    final geometry = wall.geometry;
    if ((geometry.start.x - geometry.end.x).abs() > 1e-6) {
      continue;
    }
    if ((geometry.start.x - x).abs() > 1e-6) {
      continue;
    }
    final wallMinY = math.min(geometry.start.y, geometry.end.y);
    final wallMaxY = math.max(geometry.start.y, geometry.end.y);
    if (wallMinY <= y0 + 1e-6 && wallMaxY >= y1 - 1e-6) {
      ids.add(wall.objectId);
    }
  }
  return ids;
}

List<int> _blockingWallsHorizontal(
  List<_WallEntry> walls,
  double y,
  double x0,
  double x1,
) {
  final ids = <int>[];
  for (final wall in walls) {
    final geometry = wall.geometry;
    if ((geometry.start.y - geometry.end.y).abs() > 1e-6) {
      continue;
    }
    if ((geometry.start.y - y).abs() > 1e-6) {
      continue;
    }
    final wallMinX = math.min(geometry.start.x, geometry.end.x);
    final wallMaxX = math.max(geometry.start.x, geometry.end.x);
    if (wallMinX <= x0 + 1e-6 && wallMaxX >= x1 - 1e-6) {
      ids.add(wall.objectId);
    }
  }
  return ids;
}

_ResolvedOpeningSpec? _resolveOpeningSpec({
  required Map<String, Object?> openingObject,
  required List<_WallEntry> allWalls,
}) {
  final metadata = openingObject['metadata'] is Map
      ? openingObject['metadata'] as Map
      : null;
  final explicitHostWallId =
      _toInt(metadata?['host_wall_id'] ?? metadata?['hostWallId']);

  final openingBounds = _boundsFromMap(openingObject);
  if (openingBounds == null || !openingBounds.isFinite) {
    return null;
  }

  final openingCenter = openingBounds.center;
  final hostWall = explicitHostWallId != null
      ? _wallEntryById(allWalls, explicitHostWallId)
      : _deriveHostWallForOpening(openingCenter, openingBounds, allWalls);
  if (hostWall == null) {
    return null;
  }

  final offset = _projectOffsetAlongWall(hostWall.geometry, openingCenter);
  if (offset == null) {
    return null;
  }

  final width = _toDouble(metadata?['width_meters']) ??
      _openingWidthAlongWall(hostWall.geometry, openingBounds);
  final height = _toDouble(metadata?['height_meters']) ?? openingBounds.height;
  final sill = _toDouble(metadata?['sill_height_meters']) ??
      (openingBounds.min.z - hostWall.geometry.start.z);
  if (height <= 1e-6 || width <= 1e-6) {
    return null;
  }

  final panelThickness = _toDouble(metadata?['panel_thickness_meters']) ??
      math.min(
        math.max(hostWall.geometry.thickness * 0.5, 0.05),
        hostWall.geometry.thickness,
      );

  return _ResolvedOpeningSpec(
    hostWall: hostWall,
    offsetMeters: offset.clamp(0.0, hostWall.geometry.length).toDouble(),
    widthMeters: width,
    heightMeters: height,
    sillHeightMeters: math.max(0.0, sill),
    panelThicknessMeters: panelThickness,
  );
}

_WallEntry? _deriveHostWallForOpening(
  RenderScenePoint center,
  RenderSceneBounds openingBounds,
  List<_WallEntry> allWalls,
) {
  _WallEntry? bestWall;
  var bestDistance = double.infinity;
  for (final wall in allWalls) {
    final offset = _projectOffsetAlongWall(wall.geometry, center);
    if (offset == null ||
        offset < -1e-6 ||
        offset > wall.geometry.length + 1e-6) {
      continue;
    }

    final projected = _pointAlongWall(wall.geometry, offset);
    final distance = projected.distanceTo(
      RenderScenePoint(x: center.x, y: center.y, z: projected.z),
    );
    final tolerance = math.max(wall.geometry.thickness, 0.25);
    final wallBaseZ = wall.geometry.start.z;
    final overlapsHeight =
        openingBounds.min.z < wallBaseZ + wall.heightMeters &&
            openingBounds.max.z > wallBaseZ;
    if (distance <= tolerance && overlapsHeight && distance < bestDistance) {
      bestDistance = distance;
      bestWall = wall;
    }
  }
  return bestWall;
}

_WallEntry? _wallEntryById(List<_WallEntry> walls, int objectId) {
  for (final wall in walls) {
    if (wall.objectId == objectId) {
      return wall;
    }
  }
  return null;
}

double? _projectOffsetAlongWall(
  _WallGeometry wall,
  RenderScenePoint point,
) {
  if (wall.isCurved) {
    final points = wall.path;
    var accumulated = 0.0;
    var bestDistance = double.infinity;
    double? bestOffset;
    for (var index = 1; index < points.length; index += 1) {
      final start = points[index - 1];
      final end = points[index];
      final axis = end - start;
      final lengthSquared = axis.x * axis.x + axis.y * axis.y;
      if (lengthSquared <= 1e-12) continue;
      final t = (_dot(point - start, axis) / lengthSquared).clamp(0.0, 1.0);
      final projected = start + axis.scale(t);
      final distance = math.sqrt(
        math.pow(projected.x - point.x, 2) + math.pow(projected.y - point.y, 2),
      );
      if (distance < bestDistance) {
        bestDistance = distance;
        bestOffset = accumulated + math.sqrt(lengthSquared) * t;
      }
      accumulated += math.sqrt(lengthSquared);
    }
    return bestOffset;
  }
  final axis = wall.end - wall.start;
  final lengthSquared = _dot(axis, axis);
  if (lengthSquared <= 1e-9) {
    return null;
  }
  final t = _dot(point - wall.start, axis) / lengthSquared;
  return wall.length * t;
}

RenderScenePoint _pointAlongWall(_WallGeometry wall, double offset) {
  final clamped = offset.clamp(0.0, wall.length);
  if (wall.isCurved) {
    var accumulated = 0.0;
    final points = wall.path;
    for (var index = 1; index < points.length; index += 1) {
      final start = points[index - 1];
      final end = points[index];
      final segmentLength = start.distanceTo(end);
      if (segmentLength <= 1e-9) continue;
      if (clamped <= accumulated + segmentLength ||
          index == points.length - 1) {
        final t = ((clamped - accumulated) / segmentLength).clamp(0.0, 1.0);
        return start + (end - start).scale(t);
      }
      accumulated += segmentLength;
    }
  }
  final axisUnit = _unit3(wall.end - wall.start);
  return wall.start + axisUnit.scale(clamped);
}

RenderScenePoint _wallTangentAtOffset(_WallGeometry wall, double offset) {
  if (!wall.isCurved) {
    return _unit3(wall.end - wall.start);
  }
  final points = wall.path;
  var accumulated = 0.0;
  for (var index = 1; index < points.length; index += 1) {
    final start = points[index - 1];
    final end = points[index];
    final segmentLength = start.distanceTo(end);
    if (segmentLength <= 1e-9) continue;
    if (offset <= accumulated + segmentLength || index == points.length - 1) {
      return _unit3(end - start);
    }
    accumulated += segmentLength;
  }
  return _unit3(points.last - points[points.length - 2]);
}

double _openingWidthAlongWall(
  _WallGeometry wall,
  RenderSceneBounds bounds,
) {
  if (wall.isCurved) {
    final center = bounds.center;
    final centerOffset = _projectOffsetAlongWall(wall, center);
    if (centerOffset == null) return 0.0;
    final half = math.max(bounds.width, bounds.depth) * 0.5;
    return math.max(half * 2.0, 0.0);
  }
  final axisUnit = _unit3(wall.end - wall.start);
  final corners = _boundsCorners(bounds);
  var minAlong = double.infinity;
  var maxAlong = double.negativeInfinity;
  for (final corner in corners) {
    final along = _dot(corner - wall.start, axisUnit);
    minAlong = math.min(minAlong, along);
    maxAlong = math.max(maxAlong, along);
  }
  return math.max(maxAlong - minAlong, 0.0);
}

_BuiltMeshResult _buildWallMeshWithOpenings({
  required _WallGeometry geometry,
  required double heightMeters,
  required List<_OpeningCutSpec> openings,
  required List<RenderScenePoint> profilePolygon,
}) {
  final positions = <RenderScenePoint>[];
  final indices = <int>[];
  final axisUnit = _unit3(geometry.end - geometry.start);
  final normal = RenderScenePoint(x: -axisUnit.y, y: axisUnit.x, z: 0.0);
  final localProfile = profilePolygon
      .map(
        (point) => RenderScenePoint(
          x: _dot(point - geometry.start, axisUnit),
          y: _dot(point - geometry.start, normal),
          z: 0.0,
        ),
      )
      .toList(growable: false);
  double projectX(RenderScenePoint point) {
    final local = point - geometry.start;
    return _dot(local, axisUnit);
  }

  final projectedXs = profilePolygon.map(projectX).toList(growable: false);
  final minX = projectedXs.reduce(math.min);
  final maxX = projectedXs.reduce(math.max);

  RenderScenePoint worldPoint(double localX, double localY, double localZ) {
    return RenderScenePoint(
      x: geometry.start.x + axisUnit.x * localX + normal.x * localY,
      y: geometry.start.y + axisUnit.y * localX + normal.y * localY,
      z: geometry.start.z + localZ,
    );
  }

  final xBreaks = _sortedUniqueBreaks(<double>[
    minX,
    maxX,
    for (final opening in openings) ...<double>[
      opening.startOffset.clamp(minX, maxX),
      opening.endOffset.clamp(minX, maxX),
    ],
  ]);

  for (var index = 0; index + 1 < xBreaks.length; index += 1) {
    final x0 = xBreaks[index];
    final x1 = xBreaks[index + 1];
    if ((x1 - x0).abs() <= 1e-6) {
      continue;
    }

    final overlappingOpenings = openings
        .where((opening) => opening.startOffset < x1 - 1e-6)
        .where((opening) => opening.endOffset > x0 + 1e-6)
        .toList(growable: false);

    final clippedProfile = _clipPolygonByXRange(localProfile, x0, x1);
    if (clippedProfile.length < 3) {
      continue;
    }

    if (overlappingOpenings.isEmpty) {
      _appendExtrudedPolygonMesh(
        positions: positions,
        indices: indices,
        worldPoint: worldPoint,
        polygon: clippedProfile,
        z0: 0.0,
        z1: heightMeters,
      );
      continue;
    }

    final zBreaks = _sortedUniqueBreaks(<double>[
      0.0,
      heightMeters,
      for (final opening in overlappingOpenings) ...<double>[
        opening.bottomZ.clamp(0.0, heightMeters),
        opening.topZ.clamp(0.0, heightMeters),
      ],
    ]);

    for (var zIndex = 0; zIndex + 1 < zBreaks.length; zIndex += 1) {
      final z0 = zBreaks[zIndex];
      final z1 = zBreaks[zIndex + 1];
      if ((z1 - z0).abs() <= 1e-6) {
        continue;
      }
      final sampleZ = (z0 + z1) * 0.5;
      final blocked = overlappingOpenings.any(
        (opening) =>
            sampleZ > opening.bottomZ + 1e-6 && sampleZ < opening.topZ - 1e-6,
      );
      if (blocked) {
        continue;
      }
      _appendExtrudedPolygonMesh(
        positions: positions,
        indices: indices,
        worldPoint: worldPoint,
        polygon: clippedProfile,
        z0: z0,
        z1: z1,
      );
    }
  }

  final bounds = positions.isEmpty
      ? RenderSceneBounds.zero()
      : RenderSceneBounds.union(
          positions.map(
            (point) => RenderSceneBounds.normalized(min: point, max: point),
          ),
        );
  return _BuiltMeshResult(
    mesh: <String, Object?>{
      'positions': positions.map((point) => point.toJson()).toList(),
      'indices': indices,
    },
    bounds: bounds,
  );
}

_BuiltMeshResult _buildOpeningMesh(_ResolvedOpeningSpec spec) {
  final positions = <RenderScenePoint>[];
  final indices = <int>[];
  final axisUnit = _wallTangentAtOffset(
    spec.hostWall.geometry,
    spec.offsetMeters,
  );
  final normal = RenderScenePoint(x: -axisUnit.y, y: axisUnit.x, z: 0.0);

  RenderScenePoint worldPoint(double localX, double localY, double localZ) {
    if (spec.hostWall.geometry.isCurved) {
      final centerlinePoint = _pointAlongWall(
        spec.hostWall.geometry,
        localX,
      );
      final tangent = _wallTangentAtOffset(
        spec.hostWall.geometry,
        localX,
      );
      final localNormal = RenderScenePoint(
        x: -tangent.y,
        y: tangent.x,
        z: 0.0,
      );
      return RenderScenePoint(
        x: centerlinePoint.x + localNormal.x * localY,
        y: centerlinePoint.y + localNormal.y * localY,
        z: spec.hostWall.geometry.start.z + localZ,
      );
    }
    return RenderScenePoint(
      x: spec.hostWall.geometry.start.x +
          axisUnit.x * localX +
          normal.x * localY,
      y: spec.hostWall.geometry.start.y +
          axisUnit.y * localX +
          normal.y * localY,
      z: spec.hostWall.geometry.start.z + localZ,
    );
  }

  _appendBoxMesh(
    positions: positions,
    indices: indices,
    cornerBuilder: worldPoint,
    x0: spec.offsetMeters - spec.widthMeters * 0.5,
    x1: spec.offsetMeters + spec.widthMeters * 0.5,
    y0: -spec.panelThicknessMeters * 0.5,
    y1: spec.panelThicknessMeters * 0.5,
    z0: spec.sillHeightMeters,
    z1: spec.sillHeightMeters + spec.heightMeters,
  );

  final bounds = RenderSceneBounds.union(
    positions
        .map((point) => RenderSceneBounds.normalized(min: point, max: point)),
  );
  return _BuiltMeshResult(
    mesh: <String, Object?>{
      'positions': positions.map((point) => point.toJson()).toList(),
      'indices': indices,
    },
    bounds: bounds,
  );
}

_BuiltMeshResult _buildCurvedWallMeshWithOpenings({
  required _WallGeometry geometry,
  required double heightMeters,
  required List<_OpeningCutSpec> openings,
}) {
  final positions = <RenderScenePoint>[];
  final indices = <int>[];
  final path = geometry.path;
  var accumulated = 0.0;
  for (var index = 1; index < path.length; index += 1) {
    final start = path[index - 1];
    final end = path[index];
    final segmentLength = start.distanceTo(end);
    if (segmentLength <= 1e-9) continue;
    final segmentStart = accumulated;
    final segmentEnd = accumulated + segmentLength;
    final breaks = _sortedUniqueBreaks(<double>[
      segmentStart,
      segmentEnd,
      for (final opening in openings) ...<double>[
        opening.startOffset.clamp(segmentStart, segmentEnd),
        opening.endOffset.clamp(segmentStart, segmentEnd),
      ],
    ]);
    final tangent = _unit3(end - start);
    final normal = RenderScenePoint(x: -tangent.y, y: tangent.x, z: 0.0);
    RenderScenePoint cornerBuilder(double offset, double side, double z) {
      final t = ((offset - segmentStart) / segmentLength).clamp(0.0, 1.0);
      final center = start + (end - start).scale(t);
      return RenderScenePoint(
        x: center.x + normal.x * side,
        y: center.y + normal.y * side,
        z: geometry.start.z + z,
      );
    }

    for (var breakIndex = 0; breakIndex + 1 < breaks.length; breakIndex += 1) {
      final x0 = breaks[breakIndex];
      final x1 = breaks[breakIndex + 1];
      if (x1 - x0 <= 1e-6) continue;
      final segmentOpenings = openings
          .where((opening) =>
              opening.startOffset < x1 - 1e-6 && opening.endOffset > x0 + 1e-6)
          .toList(growable: false);
      final zBreaks = _sortedUniqueBreaks(<double>[
        0.0,
        heightMeters,
        for (final opening in segmentOpenings) ...<double>[
          opening.bottomZ.clamp(0.0, heightMeters),
          opening.topZ.clamp(0.0, heightMeters),
        ],
      ]);
      for (var zIndex = 0; zIndex + 1 < zBreaks.length; zIndex += 1) {
        final z0 = zBreaks[zIndex];
        final z1 = zBreaks[zIndex + 1];
        if (z1 - z0 <= 1e-6) continue;
        final sampleZ = (z0 + z1) * 0.5;
        final blocked = segmentOpenings.any((opening) =>
            sampleZ > opening.bottomZ + 1e-6 && sampleZ < opening.topZ - 1e-6);
        if (blocked) continue;
        _appendBoxMesh(
          positions: positions,
          indices: indices,
          cornerBuilder: cornerBuilder,
          x0: x0,
          x1: x1,
          y0: -geometry.thickness * 0.5,
          y1: geometry.thickness * 0.5,
          z0: z0,
          z1: z1,
        );
      }
    }
    accumulated = segmentEnd;
  }
  final bounds = positions.isEmpty
      ? RenderSceneBounds.zero()
      : RenderSceneBounds.union(
          positions.map(
            (point) => RenderSceneBounds.normalized(min: point, max: point),
          ),
        );
  return _BuiltMeshResult(
    mesh: <String, Object?>{
      'positions': positions.map((point) => point.toJson()).toList(),
      'indices': indices,
    },
    bounds: bounds,
  );
}

void _appendBoxMesh({
  required List<RenderScenePoint> positions,
  required List<int> indices,
  required RenderScenePoint Function(double x, double y, double z)
      cornerBuilder,
  required double x0,
  required double x1,
  required double y0,
  required double y1,
  required double z0,
  required double z1,
}) {
  final baseIndex = positions.length;
  final corners = <RenderScenePoint>[
    cornerBuilder(x0, y0, z0),
    cornerBuilder(x1, y0, z0),
    cornerBuilder(x1, y1, z0),
    cornerBuilder(x0, y1, z0),
    cornerBuilder(x0, y0, z1),
    cornerBuilder(x1, y0, z1),
    cornerBuilder(x1, y1, z1),
    cornerBuilder(x0, y1, z1),
  ];
  positions.addAll(corners);
  indices.addAll(<int>[
    baseIndex + 0,
    baseIndex + 2,
    baseIndex + 1,
    baseIndex + 0,
    baseIndex + 3,
    baseIndex + 2,
    baseIndex + 4,
    baseIndex + 5,
    baseIndex + 6,
    baseIndex + 4,
    baseIndex + 6,
    baseIndex + 7,
    baseIndex + 0,
    baseIndex + 1,
    baseIndex + 5,
    baseIndex + 0,
    baseIndex + 5,
    baseIndex + 4,
    baseIndex + 1,
    baseIndex + 2,
    baseIndex + 6,
    baseIndex + 1,
    baseIndex + 6,
    baseIndex + 5,
    baseIndex + 2,
    baseIndex + 3,
    baseIndex + 7,
    baseIndex + 2,
    baseIndex + 7,
    baseIndex + 6,
    baseIndex + 3,
    baseIndex + 0,
    baseIndex + 4,
    baseIndex + 3,
    baseIndex + 4,
    baseIndex + 7,
  ]);
}

void _appendExtrudedPolygonMesh({
  required List<RenderScenePoint> positions,
  required List<int> indices,
  required RenderScenePoint Function(double x, double y, double z) worldPoint,
  required List<RenderScenePoint> polygon,
  required double z0,
  required double z1,
}) {
  if (polygon.length < 3) {
    return;
  }

  final baseIndex = positions.length;
  for (final point in polygon) {
    positions.add(worldPoint(point.x, point.y, z0));
  }
  for (final point in polygon) {
    positions.add(worldPoint(point.x, point.y, z1));
  }

  final topBase = baseIndex + polygon.length;
  for (var index = 1; index + 1 < polygon.length; index += 1) {
    indices.addAll(<int>[baseIndex, baseIndex + index + 1, baseIndex + index]);
    indices.addAll(<int>[topBase, topBase + index, topBase + index + 1]);
  }

  for (var index = 0; index < polygon.length; index += 1) {
    final next = (index + 1) % polygon.length;
    final a = baseIndex + index;
    final b = baseIndex + next;
    final c = topBase + next;
    final d = topBase + index;
    indices.addAll(<int>[a, b, c, a, c, d]);
  }
}

List<RenderScenePoint> _clipPolygonByXRange(
  List<RenderScenePoint> polygon,
  double minX,
  double maxX,
) {
  final clippedMin = _clipPolygonMinX(polygon, minX);
  if (clippedMin.length < 3) {
    return const <RenderScenePoint>[];
  }
  return _clipPolygonMaxX(clippedMin, maxX);
}

List<RenderScenePoint> _clipPolygonMinX(
  List<RenderScenePoint> polygon,
  double minX,
) {
  final result = <RenderScenePoint>[];
  for (var index = 0; index < polygon.length; index += 1) {
    final current = polygon[index];
    final next = polygon[(index + 1) % polygon.length];
    final currentInside = current.x >= minX - 1e-6;
    final nextInside = next.x >= minX - 1e-6;
    if (currentInside && nextInside) {
      result.add(next);
    } else if (currentInside && !nextInside) {
      result.add(_intersectAtX(current, next, minX));
    } else if (!currentInside && nextInside) {
      result.add(_intersectAtX(current, next, minX));
      result.add(next);
    }
  }
  return result;
}

List<RenderScenePoint> _clipPolygonMaxX(
  List<RenderScenePoint> polygon,
  double maxX,
) {
  final result = <RenderScenePoint>[];
  for (var index = 0; index < polygon.length; index += 1) {
    final current = polygon[index];
    final next = polygon[(index + 1) % polygon.length];
    final currentInside = current.x <= maxX + 1e-6;
    final nextInside = next.x <= maxX + 1e-6;
    if (currentInside && nextInside) {
      result.add(next);
    } else if (currentInside && !nextInside) {
      result.add(_intersectAtX(current, next, maxX));
    } else if (!currentInside && nextInside) {
      result.add(_intersectAtX(current, next, maxX));
      result.add(next);
    }
  }
  return result;
}

RenderScenePoint _intersectAtX(
  RenderScenePoint a,
  RenderScenePoint b,
  double targetX,
) {
  final dx = b.x - a.x;
  if (dx.abs() <= 1e-9) {
    return RenderScenePoint(x: targetX, y: a.y, z: 0.0);
  }
  final t = (targetX - a.x) / dx;
  return RenderScenePoint(
    x: targetX,
    y: a.y + (b.y - a.y) * t,
    z: 0.0,
  );
}

List<RenderScenePoint> _wallProfilePolygon(
  _WallEntry wall,
  List<_WallEntry> allWalls,
) {
  final start = wall.geometry.start;
  final end = wall.geometry.end;
  final length = wall.geometry.length;
  final thickness = wall.geometry.thickness;
  final halfThickness = thickness * 0.5;

  if (length <= 1e-6) {
    return const <RenderScenePoint>[];
  }

  final axisUnit = _unit3(end - start);
  final normal = RenderScenePoint(x: -axisUnit.y, y: axisUnit.x, z: 0.0);

  // Helper to resolve the two corners (left and right looking from point into wall)
  // for an endpoint of this wall (either start or end).
  ({RenderScenePoint left, RenderScenePoint right}) resolveEndpointCorners({
    required RenderScenePoint point,
    required bool isStart,
  }) {
    // Unit vector pointing from 'point' into the interior of the wall
    final inward = isStart
        ? axisUnit
        : RenderScenePoint(x: -axisUnit.x, y: -axisUnit.y, z: 0.0);
    // Left and right normals relative to inward direction
    final leftNorm = RenderScenePoint(x: -inward.y, y: inward.x, z: 0.0);
    final rightNorm = RenderScenePoint(x: inward.y, y: -inward.x, z: 0.0);

    // Default square cap corners
    final cornerL = point + leftNorm.scale(halfThickness);
    final cornerR = point + rightNorm.scale(halfThickness);

    // 1. Check for other walls sharing this exact endpoint (within 0.08m)
    final sharedWalls = <({_WallEntry entry, RenderScenePoint dirAway, double halfThick})>[];
    for (final other in allWalls) {
      if (other.objectId == wall.objectId) continue;
      final dStart = point.distanceTo(other.geometry.start);
      final dEnd = point.distanceTo(other.geometry.end);
      if (dStart <= 0.08 || dEnd <= 0.08) {
        final away = dStart <= 0.08
            ? _unit2(other.geometry.end - other.geometry.start)
            : _unit2(other.geometry.start - other.geometry.end);
        if (away.x.abs() > 1e-9 || away.y.abs() > 1e-9) {
          sharedWalls.add((
            entry: other,
            dirAway: away,
            halfThick: other.geometry.thickness * 0.5,
          ));
        }
      }
    }

    if (sharedWalls.isNotEmpty) {
      if (sharedWalls.length == 1) {
        // Two-wall corner (L-join) or collinear continuation
        final other = sharedWalls.first;
        final cosAngle = _dot2(inward, other.dirAway);
        if (cosAngle <= -0.99) {
          // Collinear continuation: flat square cut
          return (left: cornerL, right: cornerR);
        }

        final cross = _cross2(inward, other.dirAway);
        if (cross.abs() > 1e-4) {
          // Left and right face lines for this wall
          final lineL_pt = point + leftNorm.scale(halfThickness);
          final lineR_pt = point + rightNorm.scale(halfThickness);

          // Left and right face lines for the other wall
          final otherLeftNorm = RenderScenePoint(x: -other.dirAway.y, y: other.dirAway.x, z: 0.0);
          final otherRightNorm = RenderScenePoint(x: other.dirAway.y, y: -other.dirAway.x, z: 0.0);
          final otherL_pt = point + otherLeftNorm.scale(other.halfThick);
          final otherR_pt = point + otherRightNorm.scale(other.halfThick);

          if (cross > 0) {
            // Turning CCW: Left of this wall meets Right of other wall (inside corner)
            // Right of this wall meets Left of other wall (outer corner)
            final qInner = _planLineIntersection(
              lineL_pt,
              lineL_pt + inward,
              otherR_pt,
              otherR_pt + other.dirAway,
            );
            final qOuter = _planLineIntersection(
              lineR_pt,
              lineR_pt + inward,
              otherL_pt,
              otherL_pt + other.dirAway,
            );

            if (qInner != null && qOuter != null) {
              final maxExt = math.max(halfThickness, other.halfThick) * 3.0;
              final outerClamped = (qOuter.distanceTo(point) > maxExt)
                  ? point + _unit2(qOuter - point).scale(maxExt)
                  : qOuter;
              return (left: qInner, right: outerClamped);
            }
          } else {
            // Turning CW: Right of this wall meets Left of other wall (inside corner)
            // Left of this wall meets Right of other wall (outer corner)
            final qInner = _planLineIntersection(
              lineR_pt,
              lineR_pt + inward,
              otherL_pt,
              otherL_pt + other.dirAway,
            );
            final qOuter = _planLineIntersection(
              lineL_pt,
              lineL_pt + inward,
              otherR_pt,
              otherR_pt + other.dirAway,
            );

            if (qInner != null && qOuter != null) {
              final maxExt = math.max(halfThickness, other.halfThick) * 3.0;
              final outerClamped = (qOuter.distanceTo(point) > maxExt)
                  ? point + _unit2(qOuter - point).scale(maxExt)
                  : qOuter;
              return (left: outerClamped, right: qInner);
            }
          }
        }
      } else {
        // Multi-wall junction (3 or more walls meeting at point)
        // Check if there is a collinear pair among all walls meeting here
        final allDirs = <({int id, RenderScenePoint dir, double halfT})>[
          (id: wall.objectId, dir: inward, halfT: halfThickness),
          for (final sw in sharedWalls)
            (id: sw.entry.objectId, dir: sw.dirAway, halfT: sw.halfThick),
        ];

        int? collinearIdA;
        int? collinearIdB;
        for (var i = 0; i < allDirs.length; i++) {
          for (var j = i + 1; j < allDirs.length; j++) {
            if (_dot2(allDirs[i].dir, allDirs[j].dir) <= -0.96) {
              collinearIdA = allDirs[i].id;
              collinearIdB = allDirs[j].id;
              break;
            }
          }
          if (collinearIdA != null) break;
        }

        if (collinearIdA != null && collinearIdB != null) {
          // A continuous through-wall exists
          if (wall.objectId == collinearIdA || wall.objectId == collinearIdB) {
            // This wall is part of the continuous through-wall: keep clean flat seam
            return (left: cornerL, right: cornerR);
          } else {
            // This wall is a branch: butt flush against the continuous through-wall face
            final throughDir = allDirs.firstWhere((d) => d.id == collinearIdA).dir;
            final throughHalfT = allDirs.firstWhere((d) => d.id == collinearIdA).halfT;
            final throughNormal = RenderScenePoint(x: -throughDir.y, y: throughDir.x, z: 0.0);
            final sideSign = _dot2(inward, throughNormal) >= 0 ? 1.0 : -1.0;
            final facePt = point + throughNormal.scale(throughHalfT * sideSign);

            final lineL_pt = point + leftNorm.scale(halfThickness);
            final lineR_pt = point + rightNorm.scale(halfThickness);
            final intL = _planLineIntersection(
              lineL_pt,
              lineL_pt + inward,
              facePt,
              facePt + throughDir,
            );
            final intR = _planLineIntersection(
              lineR_pt,
              lineR_pt + inward,
              facePt,
              facePt + throughDir,
            );
            if (intL != null &&
                intR != null &&
                intL.distanceTo(point) <= throughHalfT * 3.0 &&
                intR.distanceTo(point) <= throughHalfT * 3.0) {
              return (left: intL, right: intR);
            }
          }
        } else {
          // No collinear pair (e.g. Y-junction): sort CCW by angle
          allDirs.sort((a, b) =>
              math.atan2(a.dir.y, a.dir.x).compareTo(math.atan2(b.dir.y, b.dir.x)));
          final myIdx = allDirs.indexWhere((d) => d.id == wall.objectId);
          if (myIdx >= 0) {
            final prev = allDirs[(myIdx - 1 + allDirs.length) % allDirs.length];
            final next = allDirs[(myIdx + 1) % allDirs.length];

            final lineL_pt = point + leftNorm.scale(halfThickness);
            final lineR_pt = point + rightNorm.scale(halfThickness);

            final nextR_pt = point +
                RenderScenePoint(x: next.dir.y, y: -next.dir.x, z: 0.0)
                    .scale(next.halfT);
            final prevL_pt = point +
                RenderScenePoint(x: -prev.dir.y, y: prev.dir.x, z: 0.0)
                    .scale(prev.halfT);

            final qL = _planLineIntersection(
              lineL_pt,
              lineL_pt + inward,
              nextR_pt,
              nextR_pt + next.dir,
            );
            final qR = _planLineIntersection(
              lineR_pt,
              lineR_pt + inward,
              prevL_pt,
              prevL_pt + prev.dir,
            );
            final maxR = math.max(
                    halfThickness, math.max(next.halfT, prev.halfT)) *
                2.5;

            final finalL =
                (qL != null && qL.distanceTo(point) <= maxR) ? qL : cornerL;
            final finalR =
                (qR != null && qR.distanceTo(point) <= maxR) ? qR : cornerR;
            return (left: finalL, right: finalR);
          }
        }
      }
    } else {
      // 2. Check if 'point' abuts the body of another wall (T-junction butt)
      for (final other in allWalls) {
        if (other.objectId == wall.objectId) continue;
        final oStart = other.geometry.start;
        final oEnd = other.geometry.end;
        final oAxis = oEnd - oStart;
        final oLen = other.geometry.length;
        if (oLen <= 1e-6) continue;
        final oDir = _unit2(oAxis);
        final t = _dot2(point - oStart, oDir);
        if (t > 0.05 && t < oLen - 0.05) {
          final oNorm = RenderScenePoint(x: -oDir.y, y: oDir.x, z: 0.0);
          final perpDist = _dot2(point - oStart, oNorm);
          if (perpDist.abs() <= other.geometry.thickness * 0.5 + 0.10) {
            // Point lies on this other wall's body: butt flush against its face
            final oHalfT = other.geometry.thickness * 0.5;
            final sideSign = _dot2(inward, oNorm) >= 0 ? 1.0 : -1.0;
            final facePt = oStart + oDir.scale(t) + oNorm.scale(oHalfT * sideSign);

            final lineL_pt = point + leftNorm.scale(halfThickness);
            final lineR_pt = point + rightNorm.scale(halfThickness);

            final intL = _planLineIntersection(
              lineL_pt,
              lineL_pt + inward,
              facePt,
              facePt + oDir,
            );
            final intR = _planLineIntersection(
              lineR_pt,
              lineR_pt + inward,
              facePt,
              facePt + oDir,
            );
            if (intL != null &&
                intR != null &&
                intL.distanceTo(point) <= oHalfT * 3.0 &&
                intR.distanceTo(point) <= oHalfT * 3.0) {
              return (left: intL, right: intR);
            }
          }
        }
      }
    }

    return (left: cornerL, right: cornerR);
  }

  final startCorners = resolveEndpointCorners(point: start, isStart: true);
  final endCorners = resolveEndpointCorners(point: end, isStart: false);

  // Return standard counterclockwise profile polygon:
  // [startRight, endRight, endLeft, startLeft]
  return <RenderScenePoint>[
    startCorners.right,
    endCorners.left,
    endCorners.right,
    startCorners.left,
  ];
}
