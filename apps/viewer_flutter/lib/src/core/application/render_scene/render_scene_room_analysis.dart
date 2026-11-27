import 'dart:math' as math;

import 'render_scene_models.dart';
import 'render_scene_wall_metrics.dart';

/// Read-only planar room topology detection and room boundary metadata queries.
///
/// Extracted out of the authoring fallback editor so analytics/schedules and
/// viewport inspection can detect closed rooms without depending on authoring
/// mutation code.
class RenderSceneRoomDetector {
  const RenderSceneRoomDetector._();

  /// Rebuilds lightweight plan-room objects from wall geometry.
  static RenderScene detectRooms(RenderScene scene) {
    final map = Map<String, Object?>.from(scene.toJson());
    final rawObjects = map['objects'];
    if (rawObjects is! List || rawObjects.isEmpty) {
      return scene;
    }
    final objects = rawObjects
        .whereType<Map>()
        .map((entry) => Map<String, Object?>.from(entry.cast<String, Object?>()))
        .toList(growable: true);
    if (objects.isEmpty) {
      return scene;
    }
    _normalizeWallLevelIds(objects, map['levels']);
    rebuildDetectedRooms(objects);
    map['objects'] = objects;
    final parsed = parseRenderSceneMap(
      map,
      source: '${scene.source} ~ detected rooms',
    );
    return parsed.scene ?? scene;
  }

  /// Mutates [objects] in place to replace derived room entries from current
  /// wall polygons/cells while preserving existing room names and numbers.
  static void rebuildDetectedRooms(List<Map<String, Object?>> objects) {
    final existingRooms = <_ExistingRoomData>[];
    for (final object in objects) {
      final kind = (object['kind']?.toString() ?? '').toLowerCase();
      if (kind != 'room') continue;
      final elementId = RenderSceneWallMetrics.toInt(object['element_id']) ??
          RenderSceneWallMetrics.toInt(object['elementId']);
      final metadata =
          object['metadata'] is Map ? object['metadata'] as Map : null;
      final name =
          metadata?['name']?.toString() ?? metadata?['room_name']?.toString();
      final number = metadata?['room_number']?.toString();
      final bounds = object['bounds'] is Map ? object['bounds'] as Map : null;
      final levelId = RenderSceneWallMetrics.toInt(object['level_id']) ??
          RenderSceneWallMetrics.toInt(object['levelId']);
      RenderScenePoint? centroid;
      if (bounds != null) {
        final b = RenderSceneBounds.fromJson(bounds);
        if (b != null && b.isFinite) {
          centroid = b.center;
        }
      }
      if (elementId != null) {
        existingRooms.add(_ExistingRoomData(
          elementId: elementId,
          levelId: levelId,
          name: name,
          number: number,
          centroid: centroid,
        ));
      }
    }

    objects.removeWhere(
      (object) => (object['kind']?.toString() ?? '').toLowerCase() == 'room',
    );

    final wallsByLevel = <int?, List<_RoomWallEntry>>{};
    for (final object in objects) {
      final objectId = RenderSceneWallMetrics.toInt(object['element_id']) ??
          RenderSceneWallMetrics.toInt(object['elementId']);
      final kind = (object['kind']?.toString() ?? '').toLowerCase();
      if (objectId == null || kind != 'wall') {
        continue;
      }
      final geometry = RenderSceneWallMetrics.fromMap(object);
      if (geometry == null) {
        continue;
      }
      final metadataMap =
          object['metadata'] is Map ? object['metadata'] as Map : null;
      final boundsMap =
          object['bounds'] is Map ? object['bounds'] as Map : null;
      Map? boundsMax;
      final rawBoundsMax = boundsMap == null ? null : boundsMap['max'];
      if (rawBoundsMax is Map) {
        boundsMax = rawBoundsMax;
      }
      final heightMeters =
          RenderSceneWallMetrics.toDouble(metadataMap?['height_meters']) ??
              RenderSceneWallMetrics.toDouble(boundsMax?['z']) ??
              RenderSceneWallMetrics.defaultWallHeightMeters;
      final levelId = RenderSceneWallMetrics.toInt(object['level_id']) ??
          RenderSceneWallMetrics.toInt(object['levelId']);
      wallsByLevel.putIfAbsent(levelId, () => <_RoomWallEntry>[]).add(
            _RoomWallEntry(
              objectId: objectId,
              objectMap: object,
              geometry: geometry,
              heightMeters: heightMeters,
            ),
          );
    }

    var nextId = _nextElementId(objects);
    for (final entry in wallsByLevel.entries) {
      final walls = entry.value;
      if (walls.length < 3) {
        continue;
      }

      final levelId = entry.key;
      final baseZ = walls.isEmpty ? 0.0 : walls.first.geometry.start.z;

      final planarRooms = _detectPlanarRooms(
        walls: walls,
        levelId: levelId,
        baseZ: baseZ,
        nextId: nextId,
        existingRooms: existingRooms,
      );

      if (planarRooms.isNotEmpty) {
        for (final r in planarRooms) {
          final id = RenderSceneWallMetrics.toInt(r['element_id']) ?? 0;
          if (id >= nextId) nextId = id + 1;
          objects.add(r);
        }
        continue;
      }

      if (walls.length < 4) {
        continue;
      }

      final xs = <double>{
        for (final wall in walls) wall.geometry.start.x,
        for (final wall in walls) wall.geometry.end.x,
      }.toList()
        ..sort();
      final ys = <double>{
        for (final wall in walls) wall.geometry.start.y,
        for (final wall in walls) wall.geometry.end.y,
      }.toList()
        ..sort();
      if (xs.length < 2 || ys.length < 2) {
        continue;
      }

      final xPadding = math.max(1.0, (xs.last - xs.first).abs() * 0.05);
      final yPadding = math.max(1.0, (ys.last - ys.first).abs() * 0.05);
      xs
        ..insert(0, xs.first - xPadding)
        ..add(xs.last + xPadding);
      ys
        ..insert(0, ys.first - yPadding)
        ..add(ys.last + yPadding);

      final cellColumns = xs.length - 1;
      final cellRows = ys.length - 1;
      final validCell = List<List<bool>>.generate(
        cellColumns,
        (i) => List<bool>.generate(
          cellRows,
          (j) =>
              (xs[i + 1] - xs[i]).abs() > 1e-6 &&
              (ys[j + 1] - ys[j]).abs() > 1e-6,
        ),
      );
      final outside = List<List<bool>>.generate(
        cellColumns,
        (_) => List<bool>.filled(cellRows, false),
      );

      final queue = <_GridCell>[];
      for (var i = 0; i < cellColumns; i += 1) {
        for (var j = 0; j < cellRows; j += 1) {
          if (!validCell[i][j]) {
            continue;
          }
          if (i == 0 || j == 0 || i == cellColumns - 1 || j == cellRows - 1) {
            outside[i][j] = true;
            queue.add(_GridCell(i, j));
          }
        }
      }

      while (queue.isNotEmpty) {
        final cell = queue.removeLast();
        final i = cell.i;
        final j = cell.j;
        void tryVisit(int ni, int nj, bool blocked) {
          if (ni < 0 ||
              nj < 0 ||
              ni >= cellColumns ||
              nj >= cellRows ||
              !validCell[ni][nj] ||
              outside[ni][nj] ||
              blocked) {
            return;
          }
          outside[ni][nj] = true;
          queue.add(_GridCell(ni, nj));
        }

        tryVisit(
          i - 1,
          j,
          _blockingWallsVertical(walls, xs[i], ys[j], ys[j + 1]).isNotEmpty,
        );
        tryVisit(
          i + 1,
          j,
          _blockingWallsVertical(walls, xs[i + 1], ys[j], ys[j + 1]).isNotEmpty,
        );
        tryVisit(
          i,
          j - 1,
          _blockingWallsHorizontal(walls, ys[j], xs[i], xs[i + 1]).isNotEmpty,
        );
        tryVisit(
          i,
          j + 1,
          _blockingWallsHorizontal(walls, ys[j + 1], xs[i], xs[i + 1])
              .isNotEmpty,
        );
      }

      final visited = List<List<bool>>.generate(
        cellColumns,
        (_) => List<bool>.filled(cellRows, false),
      );
      for (var startI = 0; startI < cellColumns; startI += 1) {
        for (var startJ = 0; startJ < cellRows; startJ += 1) {
          if (!validCell[startI][startJ] ||
              outside[startI][startJ] ||
              visited[startI][startJ]) {
            continue;
          }
          final cluster = <_GridCell>[];
          final roomQueue = <_GridCell>[_GridCell(startI, startJ)];
          visited[startI][startJ] = true;
          while (roomQueue.isNotEmpty) {
            final cell = roomQueue.removeLast();
            cluster.add(cell);
            final i = cell.i;
            final j = cell.j;
            void tryRoom(int ni, int nj, bool blocked) {
              if (ni < 0 ||
                  nj < 0 ||
                  ni >= cellColumns ||
                  nj >= cellRows ||
                  !validCell[ni][nj] ||
                  outside[ni][nj] ||
                  visited[ni][nj] ||
                  blocked) {
                return;
              }
              visited[ni][nj] = true;
              roomQueue.add(_GridCell(ni, nj));
            }

            tryRoom(
              i - 1,
              j,
              _blockingWallsVertical(walls, xs[i], ys[j], ys[j + 1]).isNotEmpty,
            );
            tryRoom(
              i + 1,
              j,
              _blockingWallsVertical(walls, xs[i + 1], ys[j], ys[j + 1])
                  .isNotEmpty,
            );
            tryRoom(
              i,
              j - 1,
              _blockingWallsHorizontal(walls, ys[j], xs[i], xs[i + 1])
                  .isNotEmpty,
            );
            tryRoom(
              i,
              j + 1,
              _blockingWallsHorizontal(walls, ys[j + 1], xs[i], xs[i + 1])
                  .isNotEmpty,
            );
          }

          if (cluster.isEmpty) {
            continue;
          }

          final roomMap = _buildRoomObjectFromCells(
            elementId: nextId++,
            cells: cluster,
            xs: xs,
            ys: ys,
            walls: walls,
          );
          if (roomMap != null) {
            objects.add(roomMap);
          }
        }
      }
    }
  }

  static List<int> roomBoundaryWallIds(RenderSceneObject room) {
    final raw = room.metadata['boundary_wall_ids'];
    if (raw is List) {
      return raw
          .map(RenderSceneWallMetrics.toInt)
          .whereType<int>()
          .toSet()
          .toList(growable: false);
    }
    if (raw is String && raw.isNotEmpty) {
      return raw
          .split(',')
          .map((value) => int.tryParse(value.trim()))
          .whereType<int>()
          .toSet()
          .toList(growable: false);
    }
    return const <int>[];
  }

  static bool pointInPlanPolygon(
    RenderScenePoint point,
    List<RenderScenePoint> polygon,
  ) {
    var inside = false;
    for (var index = 0, previous = polygon.length - 1;
        index < polygon.length;
        previous = index++) {
      final a = polygon[index];
      final b = polygon[previous];
      final crosses = (a.y > point.y) != (b.y > point.y);
      if (crosses &&
          point.x <
              (b.x - a.x) *
                      (point.y - a.y) /
                      ((b.y - a.y).abs() <= 1e-12 ? 1e-12 : b.y - a.y) +
                  a.x) {
        inside = !inside;
      }
    }
    return inside;
  }

  static void _normalizeWallLevelIds(
    List<Map<String, Object?>> objects,
    Object? rawLevels,
  ) {
    if (rawLevels is! List) return;
    final knownLevelIds = <int>{};
    for (final entry in rawLevels) {
      if (entry is! Map) continue;
      final id = RenderSceneWallMetrics.toInt(entry['level_id']) ??
          RenderSceneWallMetrics.toInt(entry['levelId']);
      if (id != null) knownLevelIds.add(id);
    }
    if (knownLevelIds.isEmpty) return;
    for (final object in objects) {
      if ((object['kind']?.toString() ?? '').toLowerCase() != 'wall') {
        continue;
      }
      final metadata = object['metadata'];
      if (metadata is! Map) continue;
      final baseId = RenderSceneWallMetrics.toInt(metadata['base_level_id']);
      if (baseId != null && knownLevelIds.contains(baseId)) {
        object['level_id'] = baseId;
      }
    }
  }
}

class _ExistingRoomData {
  _ExistingRoomData({
    required this.elementId,
    required this.levelId,
    this.name,
    this.number,
    this.centroid,
  });

  final int elementId;
  final int? levelId;
  final String? name;
  final String? number;
  final RenderScenePoint? centroid;
}

class _RoomWallEntry {
  const _RoomWallEntry({
    required this.objectId,
    required this.objectMap,
    required this.geometry,
    required this.heightMeters,
  });

  final int objectId;
  final Map<String, Object?> objectMap;
  final RenderSceneWallAxisGeometry geometry;
  final double heightMeters;
}

class _GridCell {
  const _GridCell(this.i, this.j);

  final int i;
  final int j;
}

int _nextElementId(List<Map<String, Object?>> objects) {
  var nextId = 1;
  for (final object in objects) {
    final id = RenderSceneWallMetrics.toInt(object['element_id']) ??
        RenderSceneWallMetrics.toInt(object['elementId']);
    if (id != null && id >= nextId) {
      nextId = id + 1;
    }
  }
  return nextId;
}

List<int> _blockingWallsVertical(
  List<_RoomWallEntry> walls,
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
  List<_RoomWallEntry> walls,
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

class _PlanarVertex {
  _PlanarVertex(this.id, this.x, this.y);
  final int id;
  final double x;
  final double y;
  final List<_PlanarHalfEdge> outgoing = [];

  RenderScenePoint toPoint({double z = 0.0}) =>
      RenderScenePoint(x: x, y: y, z: z);
}

class _PlanarHalfEdge {
  _PlanarHalfEdge({
    required this.from,
    required this.to,
    required this.wallId,
    required this.angle,
  });

  final _PlanarVertex from;
  final _PlanarVertex to;
  final int wallId;
  final double angle;
  late _PlanarHalfEdge twin;
  _PlanarHalfEdge? next;
  bool visited = false;
}

class _SegmentRef {
  _SegmentRef({
    required this.start,
    required this.end,
    required this.wallId,
  });

  RenderScenePoint start;
  RenderScenePoint end;
  final int wallId;
  final List<double> splitParams = [];
}

List<Map<String, Object?>> _detectPlanarRooms({
  required List<_RoomWallEntry> walls,
  required int? levelId,
  required double baseZ,
  required int nextId,
  required List<_ExistingRoomData> existingRooms,
}) {
  final segments = <_SegmentRef>[];
  for (final wall in walls) {
    final s = wall.geometry.start;
    final e = wall.geometry.end;
    if (s.distanceTo(e) > 0.05) {
      segments.add(_SegmentRef(start: s, end: e, wallId: wall.objectId));
    }
  }
  if (segments.length < 3) return const <Map<String, Object?>>[];

  const toleranceMeters = 0.35;
  const toleranceSq = toleranceMeters * toleranceMeters;

  for (var i = 0; i < segments.length; i++) {
    final segI = segments[i];
    final ab = segI.end - segI.start;
    final lenSq = ab.x * ab.x + ab.y * ab.y;
    if (lenSq < 1e-6) continue;

    for (var j = 0; j < segments.length; j++) {
      if (i == j) continue;
      final segJ = segments[j];

      void checkEndpoint(RenderScenePoint p, bool isStart) {
        final t =
            ((p.x - segI.start.x) * ab.x + (p.y - segI.start.y) * ab.y) / lenSq;
        if (t >= 0.01 && t <= 0.99) {
          final projX = segI.start.x + t * ab.x;
          final projY = segI.start.y + t * ab.y;
          final distSq =
              (p.x - projX) * (p.x - projX) + (p.y - projY) * (p.y - projY);
          if (distSq <= toleranceSq) {
            segI.splitParams.add(t);
            final snapped = RenderScenePoint(x: projX, y: projY, z: p.z);
            if (isStart) {
              segJ.start = snapped;
            } else {
              segJ.end = snapped;
            }
          }
        }
      }

      checkEndpoint(segJ.start, true);
      checkEndpoint(segJ.end, false);

      if (i < j) {
        final cd = segJ.end - segJ.start;
        final cross = ab.x * cd.y - ab.y * cd.x;
        if (cross.abs() > 1e-6) {
          final qpx = segJ.start.x - segI.start.x;
          final qpy = segJ.start.y - segI.start.y;
          final t = (qpx * cd.y - qpy * cd.x) / cross;
          final u = (qpx * ab.y - qpy * ab.x) / cross;
          if (t > 0.01 && t < 0.99 && u > 0.01 && u < 0.99) {
            segI.splitParams.add(t);
            segJ.splitParams.add(u);
          }
        }
      }
    }
  }

  final vertices = <_PlanarVertex>[];
  int getOrCreateVertex(double x, double y) {
    for (var k = 0; k < vertices.length; k++) {
      final v = vertices[k];
      final dx = v.x - x;
      final dy = v.y - y;
      if (dx * dx + dy * dy <= toleranceSq) {
        return k;
      }
    }
    final id = vertices.length;
    vertices.add(_PlanarVertex(id, x, y));
    return id;
  }

  for (final seg in segments) {
    seg.splitParams.add(0.0);
    seg.splitParams.add(1.0);
    seg.splitParams.sort();
    final cleanParams = <double>[];
    for (final p in seg.splitParams) {
      if (cleanParams.isEmpty || (p - cleanParams.last).abs() > 1e-4) {
        cleanParams.add(p);
      }
    }
    final ab = seg.end - seg.start;
    for (var k = 0; k < cleanParams.length - 1; k++) {
      final t1 = cleanParams[k];
      final t2 = cleanParams[k + 1];
      final p1 = RenderScenePoint(
        x: seg.start.x + ab.x * t1,
        y: seg.start.y + ab.y * t1,
        z: seg.start.z,
      );
      final p2 = RenderScenePoint(
        x: seg.start.x + ab.x * t2,
        y: seg.start.y + ab.y * t2,
        z: seg.start.z,
      );
      if (p1.distanceTo(p2) < 0.03) continue;
      final u = getOrCreateVertex(p1.x, p1.y);
      final v = getOrCreateVertex(p2.x, p2.y);
      if (u == v) continue;

      final vU = vertices[u];
      final vV = vertices[v];
      final eUV = _PlanarHalfEdge(
        from: vU,
        to: vV,
        wallId: seg.wallId,
        angle: math.atan2(vV.y - vU.y, vV.x - vU.x),
      );
      final eVU = _PlanarHalfEdge(
        from: vV,
        to: vU,
        wallId: seg.wallId,
        angle: math.atan2(vU.y - vV.y, vU.x - vV.x),
      );
      eUV.twin = eVU;
      eVU.twin = eUV;
      vU.outgoing.add(eUV);
      vV.outgoing.add(eVU);
    }
  }

  for (final v in vertices) {
    if (v.outgoing.isEmpty) continue;
    v.outgoing.sort((a, b) => a.angle.compareTo(b.angle));
  }

  for (final v in vertices) {
    final count = v.outgoing.length;
    if (count < 2) continue;
    for (var k = 0; k < count; k++) {
      final twin = v.outgoing[k];
      final incoming = twin.twin;
      final prevIndex = (k - 1 + count) % count;
      incoming.next = v.outgoing[prevIndex];
    }
  }

  var currentNextId = nextId;
  final detectedRooms = <Map<String, Object?>>[];
  for (final v in vertices) {
    for (final e in v.outgoing) {
      if (e.visited || e.next == null) continue;
      final cycle = <_PlanarHalfEdge>[];
      var curr = e;
      while (!curr.visited) {
        curr.visited = true;
        cycle.add(curr);
        final nxt = curr.next;
        if (nxt == null) break;
        curr = nxt;
      }
      if (curr == e && cycle.length >= 3) {
        final rawPolygon = cycle
            .map((edge) => edge.from.toPoint(z: baseZ))
            .toList(growable: false);
        final signedArea = _signedPolygonArea2d(rawPolygon);
        if (signedArea > 0.10) {
          final simplified = _simplifyCollinearPoints(rawPolygon);
          if (simplified.length >= 3) {
            final area = signedArea;
            var perimeter = 0.0;
            for (var i = 0; i < simplified.length; i++) {
              perimeter += simplified[i]
                  .distanceTo(simplified[(i + 1) % simplified.length]);
            }
            final boundaryWallIds = cycle
                .map((edge) => edge.wallId)
                .toSet()
                .toList()
              ..sort();
            if (boundaryWallIds.isNotEmpty) {
              final indices = _triangulatePolygon2d(simplified);
              if (indices.isNotEmpty) {
                var minX = double.infinity;
                var minY = double.infinity;
                var maxX = double.negativeInfinity;
                var maxY = double.negativeInfinity;
                for (final p in simplified) {
                  minX = math.min(minX, p.x);
                  minY = math.min(minY, p.y);
                  maxX = math.max(maxX, p.x);
                  maxY = math.max(maxY, p.y);
                }
                final bounds = RenderSceneBounds.normalized(
                  min: RenderScenePoint(x: minX, y: minY, z: baseZ),
                  max: RenderScenePoint(x: maxX, y: maxY, z: baseZ + 0.02),
                );

                _ExistingRoomData? matched;
                for (final er in existingRooms) {
                  if (er.levelId == levelId && er.centroid != null) {
                    if (RenderSceneRoomDetector.pointInPlanPolygon(
                      er.centroid!,
                      simplified,
                    )) {
                      matched = er;
                      break;
                    }
                  }
                }
                final int roomId;
                final String roomName;
                final String roomNumber;
                if (matched != null) {
                  roomId = matched.elementId;
                  roomName = matched.name ?? 'Room $roomId';
                  roomNumber = matched.number ?? '$roomId';
                  existingRooms.remove(matched);
                } else {
                  roomId = currentNextId++;
                  roomName = 'Room $roomId';
                  roomNumber = '$roomId';
                }

                final positions = simplified
                    .map((p) =>
                        RenderScenePoint(x: p.x, y: p.y, z: baseZ + 0.01)
                            .toJson())
                    .toList(growable: false);

                detectedRooms.add(<String, Object?>{
                  'element_id': roomId,
                  'kind': 'Room',
                  'level_id': levelId,
                  'selectable': true,
                  'visible_by_default': true,
                  'revision': 1,
                  'bounds': bounds.toJson(),
                  'mesh': <String, Object?>{
                    'positions': positions,
                    'indices': indices,
                  },
                  'material_category': 'room',
                  'metadata': <String, Object?>{
                    'area_m2': area,
                    'perimeter_m': perimeter,
                    'boundary_wall_ids': boundaryWallIds,
                    'boundary_polygon':
                        simplified.map((point) => point.toJson()).toList(),
                    'room_name': roomName,
                    'name': roomName,
                    'room_number': roomNumber,
                    'level_locked': true,
                  },
                });
              }
            }
          }
        }
      }
    }
  }

  return detectedRooms;
}

double _signedPolygonArea2d(List<RenderScenePoint> points) {
  if (points.length < 3) return 0.0;
  var sum = 0.0;
  for (var i = 0; i < points.length; i++) {
    final a = points[i];
    final b = points[(i + 1) % points.length];
    sum += (a.x * b.y) - (b.x * a.y);
  }
  return sum * 0.5;
}

List<RenderScenePoint> _simplifyCollinearPoints(List<RenderScenePoint> points) {
  if (points.length < 3) return points;
  final simplified = <RenderScenePoint>[];
  for (var i = 0; i < points.length; i++) {
    final prev = points[(i - 1 + points.length) % points.length];
    final curr = points[i];
    final next = points[(i + 1) % points.length];
    final cross = (curr.x - prev.x) * (next.y - curr.y) -
        (curr.y - prev.y) * (next.x - curr.x);
    if (cross.abs() > 1e-4) {
      simplified.add(curr);
    }
  }
  return simplified;
}

List<int> _triangulatePolygon2d(List<RenderScenePoint> points) {
  final indices = <int>[];
  final n = points.length;
  if (n < 3) return indices;
  if (n == 3) return const <int>[0, 1, 2];

  final vertexIndices = List<int>.generate(n, (i) => i);
  var count = n;
  var attempts = 0;
  var i = 0;

  bool isEar(int prevIdx, int currIdx, int nextIdx) {
    final a = points[prevIdx];
    final b = points[currIdx];
    final c = points[nextIdx];
    final cross = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
    if (cross <= 1e-9) return false;

    for (final testIdx in vertexIndices) {
      if (testIdx == prevIdx || testIdx == currIdx || testIdx == nextIdx) {
        continue;
      }
      final p = points[testIdx];
      if (_pointInTriangle2d(p, a, b, c)) return false;
    }
    return true;
  }

  while (count > 3 && attempts < count * 2) {
    final prev = vertexIndices[(i - 1 + count) % count];
    final curr = vertexIndices[i % count];
    final next = vertexIndices[(i + 1) % count];

    if (isEar(prev, curr, next)) {
      indices.addAll(<int>[prev, curr, next]);
      vertexIndices.removeAt(i % count);
      count--;
      attempts = 0;
    } else {
      i++;
      attempts++;
    }
  }
  if (count == 3) {
    indices.addAll(<int>[vertexIndices[0], vertexIndices[1], vertexIndices[2]]);
  }
  return indices;
}

bool _pointInTriangle2d(
  RenderScenePoint p,
  RenderScenePoint a,
  RenderScenePoint b,
  RenderScenePoint c,
) {
  final cross1 = (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x);
  final cross2 = (c.x - b.x) * (p.y - b.y) - (c.y - b.y) * (p.x - b.x);
  final cross3 = (a.x - c.x) * (p.y - c.y) - (a.y - c.y) * (p.x - c.x);
  final hasNeg = (cross1 < -1e-9) || (cross2 < -1e-9) || (cross3 < -1e-9);
  final hasPos = (cross1 > 1e-9) || (cross2 > 1e-9) || (cross3 > 1e-9);
  return !(hasNeg && hasPos);
}

Map<String, Object?>? _buildRoomObjectFromCells({
  required int elementId,
  required List<_GridCell> cells,
  required List<double> xs,
  required List<double> ys,
  required List<_RoomWallEntry> walls,
}) {
  if (cells.isEmpty) {
    return null;
  }
  final cellSet = cells.map((cell) => '${cell.i}:${cell.j}').toSet();
  final positions = <RenderScenePoint>[];
  final indices = <int>[];
  final boundaryWallIds = <int>{};
  final levelId = walls.isEmpty
      ? null
      : RenderSceneWallMetrics.toInt(walls.first.objectMap['level_id']);
  final baseZ = walls.isEmpty ? 0.0 : walls.first.geometry.start.z;
  var area = 0.0;
  var perimeter = 0.0;
  var minX = double.infinity;
  var minY = double.infinity;
  var maxX = double.negativeInfinity;
  var maxY = double.negativeInfinity;

  for (final cell in cells) {
    final x0 = xs[cell.i];
    final x1 = xs[cell.i + 1];
    final y0 = ys[cell.j];
    final y1 = ys[cell.j + 1];
    final width = x1 - x0;
    final depth = y1 - y0;
    area += width * depth;
    minX = math.min(minX, x0);
    minY = math.min(minY, y0);
    maxX = math.max(maxX, x1);
    maxY = math.max(maxY, y1);

    final base = positions.length;
    positions.addAll(<RenderScenePoint>[
      RenderScenePoint(x: x0, y: y0, z: baseZ + 0.01),
      RenderScenePoint(x: x1, y: y0, z: baseZ + 0.01),
      RenderScenePoint(x: x1, y: y1, z: baseZ + 0.01),
      RenderScenePoint(x: x0, y: y1, z: baseZ + 0.01),
    ]);
    indices.addAll(<int>[base, base + 2, base + 1, base, base + 3, base + 2]);

    final leftKey = '${cell.i - 1}:${cell.j}';
    if (!cellSet.contains(leftKey)) {
      perimeter += depth;
      boundaryWallIds.addAll(_blockingWallsVertical(walls, x0, y0, y1));
    }
    final rightKey = '${cell.i + 1}:${cell.j}';
    if (!cellSet.contains(rightKey)) {
      perimeter += depth;
      boundaryWallIds.addAll(_blockingWallsVertical(walls, x1, y0, y1));
    }
    final bottomKey = '${cell.i}:${cell.j - 1}';
    if (!cellSet.contains(bottomKey)) {
      perimeter += width;
      boundaryWallIds.addAll(_blockingWallsHorizontal(walls, y0, x0, x1));
    }
    final topKey = '${cell.i}:${cell.j + 1}';
    if (!cellSet.contains(topKey)) {
      perimeter += width;
      boundaryWallIds.addAll(_blockingWallsHorizontal(walls, y1, x0, x1));
    }
  }

  final bounds = RenderSceneBounds.normalized(
    min: RenderScenePoint(x: minX, y: minY, z: baseZ),
    max: RenderScenePoint(x: maxX, y: maxY, z: baseZ + 0.02),
  );
  final boundaryPolygon = _roomBoundaryPolygonFromCells(cells, xs, ys)
      .map((point) => RenderScenePoint(x: point.x, y: point.y, z: baseZ))
      .toList(growable: false);
  if (boundaryPolygon.length < 3) {
    return null;
  }
  final name = 'Room $elementId';
  return <String, Object?>{
    'element_id': elementId,
    'kind': 'Room',
    'level_id': levelId,
    'selectable': true,
    'visible_by_default': true,
    'revision': 1,
    'bounds': bounds.toJson(),
    'mesh': <String, Object?>{
      'positions': positions.map((point) => point.toJson()).toList(),
      'indices': indices,
    },
    'material_category': 'room',
    'metadata': <String, Object?>{
      'area_m2': area,
      'perimeter_m': perimeter,
      'boundary_wall_ids': boundaryWallIds.toList()..sort(),
      'boundary_polygon':
          boundaryPolygon.map((point) => point.toJson()).toList(),
      'room_name': name,
      'name': name,
      'room_number': '$elementId',
      'cell_count': cells.length,
      'level_locked': true,
    },
  };
}

List<RenderScenePoint> _roomBoundaryPolygonFromCells(
  List<_GridCell> cells,
  List<double> xs,
  List<double> ys,
) {
  final edges = <String, ({int si, int sj, int ei, int ej})>{};
  String key(int si, int sj, int ei, int ej) => '$si:$sj>$ei:$ej';
  void addEdge(int si, int sj, int ei, int ej) {
    final reverse = key(ei, ej, si, sj);
    if (edges.remove(reverse) != null) return;
    edges[key(si, sj, ei, ej)] = (si: si, sj: sj, ei: ei, ej: ej);
  }

  for (final cell in cells) {
    addEdge(cell.i, cell.j, cell.i + 1, cell.j);
    addEdge(cell.i + 1, cell.j, cell.i + 1, cell.j + 1);
    addEdge(cell.i + 1, cell.j + 1, cell.i, cell.j + 1);
    addEdge(cell.i, cell.j + 1, cell.i, cell.j);
  }
  if (edges.length < 3) return const <RenderScenePoint>[];

  final byStart = <String, List<({int si, int sj, int ei, int ej})>>{};
  for (final edge in edges.values) {
    byStart.putIfAbsent('${edge.si}:${edge.sj}', () => []).add(edge);
  }
  final start = edges.values.reduce((left, right) {
    if (right.sj != left.sj) return right.sj < left.sj ? right : left;
    return right.si < left.si ? right : left;
  });
  final polygon = <RenderScenePoint>[];
  var current = start;
  final visited = <String>{};
  while (visited.length < edges.length) {
    final currentKey = key(current.si, current.sj, current.ei, current.ej);
    if (!visited.add(currentKey)) break;
    polygon.add(RenderScenePoint(
      x: xs[current.si],
      y: ys[current.sj],
      z: 0,
    ));
    if (current.ei == start.si && current.ej == start.sj) break;
    final candidates = byStart['${current.ei}:${current.ej}'];
    if (candidates == null) return const <RenderScenePoint>[];
    ({int si, int sj, int ei, int ej})? next;
    for (final candidate in candidates) {
      if (!visited.contains(
          key(candidate.si, candidate.sj, candidate.ei, candidate.ej))) {
        next = candidate;
        break;
      }
    }
    if (next == null) return const <RenderScenePoint>[];
    current = next;
  }

  final simplified = <RenderScenePoint>[];
  for (var index = 0; index < polygon.length; index += 1) {
    final previous = polygon[(index - 1 + polygon.length) % polygon.length];
    final point = polygon[index];
    final next = polygon[(index + 1) % polygon.length];
    final cross = (point.x - previous.x) * (next.y - point.y) -
        (point.y - previous.y) * (next.x - point.x);
    if (cross.abs() > 1e-9) simplified.add(point);
  }
  return simplified;
}
