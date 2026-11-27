import 'dart:math' as math;

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/application/render_scene/render_scene_room_analysis.dart';
import '../../../../core/application/render_scene/render_scene_wall_metrics.dart';
import '../geometry/wall_authoring_geometry.dart';

/// Read-only scene queries shared by viewport, authoring and documentation.
///
/// This is the lightweight query owner for wall, room, opening and surface
/// inspection on native engine scenes (without Dart mesh synthesis).
class RenderSceneQueries {
  const RenderSceneQueries._();

  static const String glassWallOpeningMessage =
      'Glass walls cannot host doors or windows. Select a solid wall.';

  static bool isGlassWall(RenderScene scene, RenderSceneObject wall) {
    if (wall.kindKey != 'wall') {
      return false;
    }

    final semanticValues = <String>[
      wall.materialCategory,
      wall.metadata['wall_type_name']?.toString() ?? '',
      wall.metadata['wall_type_category']?.toString() ?? '',
    ];
    if (semanticValues.any((value) => value.toLowerCase().contains('glass'))) {
      return true;
    }

    final profile = wall.metadata['layer_profile'];
    if (profile is! String || profile.isEmpty) {
      return false;
    }
    for (final layer in profile.split(';')) {
      final parts = layer.split(':');
      if (parts.length != 2) {
        continue;
      }
      final material = scene.materialById(int.tryParse(parts.first));
      if (material == null) {
        continue;
      }
      if (material.category.toLowerCase().contains('glass')) {
        return true;
      }
    }
    return false;
  }

  static RenderSceneObject? objectByStableId(RenderScene scene, String? id) {
    if (id == null || id.isEmpty) {
      return null;
    }
    return scene.objectByStableId(id);
  }

  static RenderSceneObject? objectById(RenderScene scene, int? id) {
    return scene.objectById(id);
  }

  static RenderScenePoint? wallStartPoint(RenderSceneObject wall) {
    return RenderSceneWallMetrics.fromObject(wall)?.start;
  }

  static RenderScenePoint? wallEndPoint(RenderSceneObject wall) {
    return RenderSceneWallMetrics.fromObject(wall)?.end;
  }

  static List<RenderScenePoint>? _explicitCurvePoints(RenderSceneObject wall) {
    final points = RenderSceneWallMetrics.curvePointsFromMetadata(wall.metadata);
    return points.length >= 2 ? points : null;
  }

  static List<RenderScenePoint> wallCenterlinePoints(RenderSceneObject wall) {
    final explicit = _explicitCurvePoints(wall);
    if (explicit != null) {
      return explicit;
    }
    final arc = wallArcGeometry(wall);
    if (arc != null && arc.points.length >= 2) {
      return arc.points;
    }
    final start = wallStartPoint(wall);
    final end = wallEndPoint(wall);
    if (start == null || end == null) return const <RenderScenePoint>[];
    return <RenderScenePoint>[start, end];
  }

  static RenderScenePoint? wallMidpointPoint(RenderSceneObject wall) {
    final centerline = wallCenterlinePoints(wall);
    if (centerline.length <= 2) return null;
    return centerline[centerline.length ~/ 2];
  }

  static WallArcGeometry? wallArcGeometry(RenderSceneObject wall) {
    if (wall.kindKey != 'wall') return null;
    final metadata = wall.metadata;
    if (metadata['curve_kind']?.toString().toLowerCase() != 'arc') {
      return null;
    }
    final start = wallStartPoint(wall);
    final end = wallEndPoint(wall);
    final centerX = RenderSceneWallMetrics.toDouble(
      metadata['curve_center_x'] ?? metadata['curveCenterX'],
    );
    final centerY = RenderSceneWallMetrics.toDouble(
      metadata['curve_center_y'] ?? metadata['curveCenterY'],
    );
    final radius = RenderSceneWallMetrics.toDouble(
      metadata['curve_radius_meters'] ?? metadata['curveRadiusMeters'],
    );
    final sweep = RenderSceneWallMetrics.toDouble(
      metadata['curve_sweep_radians'] ?? metadata['curveSweepRadians'],
    );
    if (start == null ||
        end == null ||
        centerX == null ||
        centerY == null ||
        radius == null ||
        sweep == null ||
        !radius.isFinite ||
        radius <= 1e-6 ||
        !sweep.isFinite ||
        sweep.abs() <= 1e-6 ||
        sweep.abs() > 2.0 * math.pi + 1e-6) {
      return null;
    }
    final center = RenderScenePoint(x: centerX, y: centerY, z: start.z);
    var points = _explicitCurvePoints(wall);
    if (points == null || points.length < 3) {
      final startAngle = math.atan2(start.y - center.y, start.x - center.x);
      final count =
          math.max(8, math.min(48, (radius * sweep.abs() / 0.18).ceil()));
      points = <RenderScenePoint>[
        for (var index = 0; index <= count; index += 1)
          RenderScenePoint(
            x: center.x + radius * math.cos(startAngle + sweep * index / count),
            y: center.y + radius * math.sin(startAngle + sweep * index / count),
            z: start.z,
          ),
      ];
      points[0] = start;
      points[points.length - 1] = end;
    }
    return WallArcGeometry(
      center: center,
      start: start,
      end: end,
      radiusMeters: radius,
      sweepRadians: sweep,
      points: List<RenderScenePoint>.unmodifiable(points),
    );
  }

  static double? wallThickness(RenderSceneObject wall) {
    return RenderSceneWallMetrics.fromObject(wall)?.thickness;
  }

  static double? wallLength(RenderSceneObject wall) {
    return RenderSceneWallMetrics.fromObject(wall)?.length;
  }

  static double? wallHeight(RenderSceneObject wall) {
    final metadataHeight =
        double.tryParse(wall.metadata['height_meters']?.toString() ?? '');
    if (metadataHeight != null &&
        metadataHeight.isFinite &&
        metadataHeight > 0) {
      return metadataHeight;
    }
    final boundsHeight = wall.bounds.height;
    return boundsHeight.isFinite && boundsHeight > 0 ? boundsHeight : null;
  }

  static RenderScenePoint? wallPointAtOffset(
    RenderSceneObject wall,
    double offsetMeters,
  ) {
    final points = wallCenterlinePoints(wall);
    if (points.length < 2 || !offsetMeters.isFinite) return null;
    final length = wallLength(wall) ?? _polylineLength(points);
    if (!length.isFinite || length <= 1e-9) return null;
    final target = offsetMeters.clamp(0.0, length).toDouble();
    var accumulated = 0.0;
    for (var index = 1; index < points.length; index += 1) {
      final start = points[index - 1];
      final end = points[index];
      final segmentLength = start.distanceTo(end);
      if (segmentLength <= 1e-9) continue;
      if (target <= accumulated + segmentLength || index == points.length - 1) {
        final fraction =
            ((target - accumulated) / segmentLength).clamp(0.0, 1.0);
        return start + (end - start).scale(fraction);
      }
      accumulated += segmentLength;
    }
    return points.last;
  }

  static RenderScenePoint? wallTangentAtOffset(
    RenderSceneObject wall,
    double offsetMeters,
  ) {
    final length = wallLength(wall);
    if (length == null || !length.isFinite || length <= 1e-9) return null;
    final before = wallPointAtOffset(wall, offsetMeters - 0.02);
    final after = wallPointAtOffset(wall, offsetMeters + 0.02);
    if (before == null || after == null) return null;
    final tangent = after - before;
    final tangentLength = tangent.distanceTo(RenderScenePoint.zero());
    if (!tangentLength.isFinite || tangentLength <= 1e-9) return null;
    return tangent.scale(1.0 / tangentLength);
  }

  static RenderSceneObject? openingAtPlanPoint(
    RenderScene scene,
    RenderScenePoint point, {
    double toleranceMeters = 0.45,
    int? levelId,
  }) {
    RenderSceneObject? best;
    var bestDistance = double.infinity;
    for (final opening in scene.objects) {
      if (opening.kindKey != 'door' && opening.kindKey != 'window') {
        continue;
      }
      if (levelId != null &&
          opening.levelId != null &&
          opening.levelId != levelId) {
        continue;
      }
      final hostId = int.tryParse(
        (opening.metadata['host_wall_id'] ??
                opening.metadata['hostWallId'] ??
                opening.metadata['property.host_wall_id'] ??
                '')
            .toString(),
      );
      final host = scene.objectById(hostId);
      if (host == null || host.kindKey != 'wall') {
        if (opening.bounds.isFinite) {
          final minX =
              math.min(opening.bounds.min.x, opening.bounds.max.x) - toleranceMeters;
          final maxX =
              math.max(opening.bounds.min.x, opening.bounds.max.x) + toleranceMeters;
          final minY =
              math.min(opening.bounds.min.y, opening.bounds.max.y) - toleranceMeters;
          final maxY =
              math.max(opening.bounds.min.y, opening.bounds.max.y) + toleranceMeters;
          if (point.x >= minX &&
              point.x <= maxX &&
              point.y >= minY &&
              point.y <= maxY) {
            final cx = (opening.bounds.min.x + opening.bounds.max.x) * 0.5;
            final cy = (opening.bounds.min.y + opening.bounds.max.y) * 0.5;
            final dx = point.x - cx;
            final dy = point.y - cy;
            final d = math.sqrt(dx * dx + dy * dy);
            if (d < bestDistance) {
              bestDistance = d;
              best = opening;
            }
          }
        }
        continue;
      }
      final hostGeometry = RenderSceneWallMetrics.fromObject(host);
      final openingStart = RenderScenePoint.fromJson(
        opening.metadata['axis_start'] ?? opening.metadata['axisStart'],
      );
      final openingEnd = RenderScenePoint.fromJson(
        opening.metadata['axis_end'] ?? opening.metadata['axisEnd'],
      );
      final openingPanelThickness =
          RenderSceneWallMetrics.toDouble(
                opening.metadata['panel_thickness_meters'],
              ) ??
              RenderSceneWallMetrics.toDouble(
                opening.metadata['panelThicknessMeters'],
              );
      final resolvedThickness = hostGeometry?.thickness ??
          (openingPanelThickness == null
              ? null
              : math.max(openingPanelThickness * 2.0, 0.08));
      final geometry = hostGeometry?.isCurved == true ||
              openingStart == null ||
              openingEnd == null ||
              resolvedThickness == null
          ? hostGeometry
          : RenderSceneWallAxisGeometry(
              start: openingStart,
              end: openingEnd,
              thickness: resolvedThickness,
              centerline:
                  hostGeometry?.centerline ?? const <RenderScenePoint>[],
            );
      final metaOffset =
          RenderSceneWallMetrics.toDouble(opening.metadata['offset_meters']);
      var width =
          RenderSceneWallMetrics.toDouble(opening.metadata['width_meters']);
      if ((width == null || !width.isFinite || width <= 1e-9) &&
          opening.bounds.isFinite) {
        width = math.max(opening.bounds.width, opening.bounds.depth);
      }
      if (geometry == null ||
          width == null ||
          !width.isFinite ||
          width <= 1e-9) {
        continue;
      }
      double? offset;
      if (opening.bounds.isFinite) {
        offset = _projectOffsetAlongWall(geometry, opening.bounds.center);
      }
      offset ??= metaOffset;
      if (offset == null || !offset.isFinite) {
        continue;
      }

      final clampedOffset = offset.clamp(0.0, geometry.length);
      final halfWidth = width * 0.5;
      final first = _pointAlongWall(geometry, clampedOffset - halfWidth);
      final second = _pointAlongWall(geometry, clampedOffset + halfWidth);
      final tangent = _wallTangentAtOffset(geometry, clampedOffset);
      final normal = RenderScenePoint(x: -tangent.y, y: tangent.x, z: 0);
      final halfThickness = (geometry.thickness * 0.5).clamp(0.04, 0.30);

      final distances = <double>[
        _distanceToPlanSegment(point, first, second),
        _distanceToPlanSegment(
          point,
          first + normal.scale(halfThickness),
          first - normal.scale(halfThickness),
        ),
        _distanceToPlanSegment(
          point,
          second + normal.scale(halfThickness),
          second - normal.scale(halfThickness),
        ),
      ];

      if (opening.kindKey == 'window') {
        final glassOffset = halfThickness * 0.70;
        distances
          ..add(_distanceToPlanSegment(
            point,
            first + normal.scale(glassOffset),
            second + normal.scale(glassOffset),
          ))
          ..add(_distanceToPlanSegment(
            point,
            first - normal.scale(glassOffset),
            second - normal.scale(glassOffset),
          ));
      } else {
        final openEnd = first + normal.scale(width);
        distances.add(_distanceToPlanSegment(point, first, openEnd));
        final startAngle = math.atan2(
          second.y - first.y,
          second.x - first.x,
        );
        final endAngle = math.atan2(
          openEnd.y - first.y,
          openEnd.x - first.x,
        );
        var sweep = endAngle - startAngle;
        while (sweep > math.pi) {
          sweep -= math.pi * 2.0;
        }
        while (sweep < -math.pi) {
          sweep += math.pi * 2.0;
        }
        var previous = second;
        for (var index = 1; index <= 16; index += 1) {
          final angle = startAngle + sweep * (index / 16.0);
          final current = first +
              RenderScenePoint(
                x: math.cos(angle) * width,
                y: math.sin(angle) * width,
                z: 0,
              );
          distances.add(_distanceToPlanSegment(point, previous, current));
          previous = current;
        }
      }

      final distance = distances.reduce(math.min);
      final hitTolerance = math.max(toleranceMeters, 0.18);
      if (distance <= hitTolerance && distance < bestDistance) {
        bestDistance = distance;
        best = opening;
      }
    }
    return best;
  }

  static int? wallLevelId(RenderSceneObject wall) {
    return wall.levelId;
  }

  static RenderScenePoint? wallAxisDirection(RenderSceneObject wall) {
    final geometry = RenderSceneWallMetrics.fromObject(wall);
    if (geometry == null) {
      return null;
    }
    final delta = geometry.end - geometry.start;
    final length = geometry.length;
    if (length <= 1e-9) {
      return null;
    }
    return RenderScenePoint(
      x: delta.x / length,
      y: delta.y / length,
      z: delta.z / length,
    );
  }

  static RenderScenePoint? wallPerpendicularDirection(RenderSceneObject wall) {
    final axis = wallAxisDirection(wall);
    if (axis == null) {
      return null;
    }
    return RenderScenePoint(x: -axis.y, y: axis.x, z: 0);
  }

  static RenderScenePoint? wallCenterPoint(RenderSceneObject wall) {
    final geometry = RenderSceneWallMetrics.fromObject(wall);
    if (geometry == null) {
      return null;
    }
    return RenderScenePoint(
      x: (geometry.start.x + geometry.end.x) * 0.5,
      y: (geometry.start.y + geometry.end.y) * 0.5,
      z: (geometry.start.z + geometry.end.z) * 0.5,
    );
  }

  static RenderScenePoint? projectModelPointToWallOffset(
    RenderSceneObject hostWall,
    RenderScenePoint point,
  ) {
    final geometry = RenderSceneWallMetrics.fromObject(hostWall);
    if (geometry == null) {
      return null;
    }
    final axis = geometry.end - geometry.start;
    final axisLength = geometry.length;
    if (axisLength <= 1e-9) {
      return null;
    }
    final toPoint = point - geometry.start;
    final t = (_dot(toPoint, axis) / (axisLength * axisLength)).clamp(0.0, 1.0);
    return geometry.start + axis.scale(t);
  }

  static double? wallOffsetMeters(
    RenderSceneObject hostWall,
    RenderScenePoint point,
  ) {
    final geometry = RenderSceneWallMetrics.fromObject(hostWall);
    if (geometry == null) {
      return null;
    }
    if (geometry.isCurved && geometry.path.length >= 2) {
      final points = geometry.path;
      var bestDistanceSquared = double.infinity;
      var bestOffset = 0.0;
      var accumulated = 0.0;
      for (var i = 0; i + 1 < points.length; i++) {
        final p0 = points[i];
        final p1 = points[i + 1];
        final seg = p1 - p0;
        final segLenSq = _dot(seg, seg);
        final segLen = math.sqrt(segLenSq);
        if (segLen <= 1e-9) continue;
        final toPt = point - p0;
        final t = (_dot(toPt, seg) / segLenSq).clamp(0.0, 1.0);
        final proj = p0 + seg.scale(t);
        final diff = point - proj;
        final distSq = _dot(diff, diff);
        if (distSq < bestDistanceSquared) {
          bestDistanceSquared = distSq;
          bestOffset = accumulated + (segLen * t);
        }
        accumulated += segLen;
      }
      return bestOffset.clamp(0.0, geometry.length);
    }

    final axis = geometry.end - geometry.start;
    final axisLength = geometry.length;
    if (axisLength <= 1e-9) {
      return null;
    }
    final toPoint = point - geometry.start;
    final t = (_dot(toPoint, axis) / (axisLength * axisLength)).clamp(0.0, 1.0);
    return axisLength * t;
  }

  static RenderSceneObject? hostWallForOpening(
    RenderScene scene,
    RenderScenePoint point, {
    double toleranceMeters = 0.35,
  }) {
    RenderSceneObject? bestWall;
    var bestDistance = double.infinity;

    for (final object in scene.objects) {
      if (object.kindKey != 'wall') {
        continue;
      }
      final geometry = RenderSceneWallMetrics.fromObject(object);
      if (geometry == null) {
        continue;
      }

      final double distance;
      if (geometry.isCurved && geometry.path.length >= 2) {
        var minSegDist = double.infinity;
        for (var i = 0; i + 1 < geometry.path.length; i++) {
          final d = _distanceToPlanSegment(
            point,
            geometry.path[i],
            geometry.path[i + 1],
          );
          if (d < minSegDist) minSegDist = d;
        }
        distance = minSegDist;
      } else {
        distance = _distanceToPlanSegment(point, geometry.start, geometry.end);
      }
      if (distance < bestDistance && distance <= toleranceMeters) {
        bestDistance = distance;
        bestWall = object;
      }
    }
    return bestWall;
  }

  static RenderScenePoint? openingCenterPoint({
    required RenderSceneObject hostWall,
    required double offsetMeters,
  }) {
    final geometry = RenderSceneWallMetrics.fromObject(hostWall);
    if (geometry == null) {
      return null;
    }
    final length = geometry.length;
    if (length <= 1e-9) {
      return null;
    }
    final clamped = offsetMeters.clamp(0.0, length);
    final axis = geometry.end - geometry.start;
    return geometry.start + axis.scale(clamped / length);
  }

  static RenderSceneBounds sceneBoundsForObjects(
      List<RenderSceneObject> objects) {
    return RenderSceneBounds.union(
      objects.map((object) => object.bounds),
      fallback: RenderSceneBounds.zero(),
    );
  }

  static List<RenderScenePoint> wallSnapPoints(RenderScene scene) {
    final points = <RenderScenePoint>[];
    for (final object in scene.objects) {
      if (object.kindKey != 'wall') {
        continue;
      }
      final start = wallStartPoint(object);
      final end = wallEndPoint(object);
      if (start != null) {
        points.add(start);
      }
      if (end != null) {
        points.add(end);
      }
    }
    return points;
  }

  static RenderSceneBounds? surfaceBoundsForWalls(
      List<RenderSceneObject> walls) {
    final validBounds = <RenderSceneBounds>[
      for (final wall in walls)
        if (wall.kindKey == 'wall' &&
            wall.bounds.isFinite &&
            wall.bounds.width > 1e-6 &&
            wall.bounds.depth > 1e-6)
          wall.bounds,
    ];
    if (validBounds.length < 2) {
      return null;
    }
    final union = RenderSceneBounds.union(validBounds);
    return RenderSceneBounds.normalized(
      min: RenderScenePoint(x: union.min.x, y: union.min.y, z: 0),
      max: RenderScenePoint(x: union.max.x, y: union.max.y, z: 0),
    );
  }

  static List<RenderScenePoint>? surfacePolygonForWalls(
    List<RenderSceneObject> walls, {
    double toleranceMeters = 0.45,
  }) {
    final segments = <({
      RenderScenePoint start,
      RenderScenePoint end,
      List<RenderScenePoint> path,
    })>[];
    for (final wall in walls) {
      if (wall.kindKey != 'wall') {
        continue;
      }
      final start = wallStartPoint(wall);
      final end = wallEndPoint(wall);
      if (start == null || end == null || start.distanceTo(end) <= 1e-6) {
        continue;
      }
      final centerline = wallCenterlinePoints(wall);
      final path = centerline.length >= 2
          ? List<RenderScenePoint>.from(centerline)
          : <RenderScenePoint>[start, end];
      path[0] = start;
      path[path.length - 1] = end;
      segments.add((
        start: start,
        end: end,
        path: List<RenderScenePoint>.unmodifiable(path),
      ));
    }
    if (segments.length < 3) {
      return null;
    }

    List<RenderScenePoint>? traceFrom(bool reverseFirst) {
      final first = segments.first;
      final oriented = <({
        RenderScenePoint start,
        RenderScenePoint end,
        List<RenderScenePoint> path,
      })>[
        reverseFirst
            ? (
                start: first.end,
                end: first.start,
                path: first.path.reversed.toList(growable: false),
              )
            : (
                start: first.start,
                end: first.end,
                path: first.path,
              ),
      ];
      final used = <bool>[...List<bool>.filled(segments.length, false)];
      used[0] = true;

      while (oriented.length < segments.length) {
        final current = oriented.last.end;
        var bestIndex = -1;
        var bestDistance = double.infinity;
        var reverse = false;
        for (var index = 1; index < segments.length; index += 1) {
          if (used[index]) continue;
          final segment = segments[index];
          final startDistance = _planDistance2(segment.start, current);
          final endDistance = _planDistance2(segment.end, current);
          final candidateDistance = math.min(startDistance, endDistance);
          if (candidateDistance <= toleranceMeters &&
              candidateDistance < bestDistance) {
            bestIndex = index;
            bestDistance = candidateDistance;
            reverse = endDistance < startDistance;
          }
        }
        if (bestIndex < 0) return null;
        final segment = segments[bestIndex];
        oriented.add(
          reverse
              ? (
                  start: segment.end,
                  end: segment.start,
                  path: segment.path.reversed.toList(growable: false),
                )
              : (
                  start: segment.start,
                  end: segment.end,
                  path: segment.path,
                ),
        );
        used[bestIndex] = true;
      }

      if (_planDistance2(oriented.last.end, oriented.first.start) >
          toleranceMeters) {
        return null;
      }

      if (oriented.any((segment) => segment.path.length > 2)) {
        final curvedPolygon = <RenderScenePoint>[];
        for (final segment in oriented) {
          for (var pathIndex = 0;
              pathIndex < segment.path.length;
              pathIndex += 1) {
            final point = segment.path[pathIndex];
            if (curvedPolygon.isNotEmpty &&
                pathIndex == 0 &&
                _samePlanPoint(curvedPolygon.last, point, toleranceMeters)) {
              continue;
            }
            curvedPolygon.add(point);
          }
        }
        if (curvedPolygon.length > 1 &&
            _samePlanPoint(
              curvedPolygon.first,
              curvedPolygon.last,
              toleranceMeters,
            )) {
          curvedPolygon.removeLast();
        }
        if (curvedPolygon.length < 3 ||
            _polygonArea2d(curvedPolygon).abs() <= 1e-6) {
          return null;
        }
        return curvedPolygon;
      }

      final polygon = <RenderScenePoint>[];
      for (var index = 0; index < oriented.length; index += 1) {
        final previous =
            oriented[(index - 1 + oriented.length) % oriented.length];
        final current = oriented[index];
        final intersection = _planLineIntersection(
          previous.start,
          previous.end,
          current.start,
          current.end,
        );
        final corner = intersection != null &&
                _planDistance2(intersection, previous.end) <=
                    toleranceMeters * 4.0 &&
                _planDistance2(intersection, current.start) <=
                    toleranceMeters * 4.0
            ? intersection
            : RenderScenePoint(
                x: (previous.end.x + current.start.x) * 0.5,
                y: (previous.end.y + current.start.y) * 0.5,
                z: current.start.z,
              );
        polygon.add(corner);
      }

      final simplified = <RenderScenePoint>[];
      for (final point in polygon) {
        if (simplified.isEmpty ||
            !_samePlanPoint(simplified.last, point, toleranceMeters)) {
          simplified.add(point);
        }
      }
      if (simplified.length >= 2 &&
          _samePlanPoint(simplified.first, simplified.last, toleranceMeters)) {
        simplified.removeLast();
      }
      if (simplified.length < 3 || _polygonArea2d(simplified).abs() <= 1e-6) {
        return null;
      }
      return simplified;
    }

    return traceFrom(false) ?? traceFrom(true);
  }

  static List<int> roomBoundaryWallIds(RenderSceneObject room) =>
      RenderSceneRoomDetector.roomBoundaryWallIds(room);

  static List<RenderScenePoint>? roomBoundaryPolygon(
    RenderScene scene,
    RenderSceneObject room, {
    double toleranceMeters = 0.45,
  }) {
    final rawPolygon = room.metadata['boundary_polygon'];
    if (rawPolygon is List) {
      final polygon = rawPolygon
          .map(RenderScenePoint.fromJson)
          .whereType<RenderScenePoint>()
          .toList(growable: false);
      if (polygon.length >= 3 && _polygonArea2d(polygon).abs() > 1e-6) {
        return polygon;
      }
    }
    if (rawPolygon is String && rawPolygon.isNotEmpty) {
      final polygon = rawPolygon
          .split(';')
          .map((entry) {
            final coordinates = entry.split(',');
            if (coordinates.length != 2) return null;
            final x = double.tryParse(coordinates[0].trim());
            final y = double.tryParse(coordinates[1].trim());
            if (x == null || y == null) return null;
            return RenderScenePoint(x: x, y: y, z: room.bounds.min.z);
          })
          .whereType<RenderScenePoint>()
          .toList(growable: false);
      if (polygon.length >= 3 && _polygonArea2d(polygon).abs() > 1e-6) {
        return polygon;
      }
    }
    final ids = roomBoundaryWallIds(room).toSet();
    if (ids.length < 3) return null;
    final walls = scene.objects
        .where((object) => ids.contains(object.elementId))
        .where((object) => object.kindKey == 'wall')
        .toList(growable: false);
    return surfacePolygonForWalls(walls, toleranceMeters: toleranceMeters);
  }

  static RenderSceneObject? roomContainingPoint(
    RenderScene scene,
    RenderScenePoint point, {
    int? levelId,
  }) {
    RenderSceneObject? bestRoom;
    var bestArea = double.infinity;

    for (final object in scene.objects) {
      if (object.kindKey != 'room') {
        continue;
      }
      if (levelId != null && object.levelId != levelId) {
        continue;
      }

      final bounds = object.bounds;
      if (!bounds.isFinite) {
        continue;
      }

      final insideX = point.x >= bounds.min.x && point.x <= bounds.max.x;
      final insideY = point.y >= bounds.min.y && point.y <= bounds.max.y;
      if (!insideX || !insideY) {
        continue;
      }

      final polygon = roomBoundaryPolygon(scene, object);
      if (polygon != null &&
          !RenderSceneRoomDetector.pointInPlanPolygon(point, polygon)) {
        continue;
      }
      final area = polygon == null
          ? bounds.width * bounds.depth
          : _polygonArea2d(polygon).abs();
      if (area < bestArea) {
        bestArea = area;
        bestRoom = object;
      }
    }

    return bestRoom;
  }

  /// Removes [target] (and its hosted openings when deleting a wall) without
  /// synthesizing replacement meshes in Dart.
  static RenderScene deleteObject({
    required RenderScene scene,
    required RenderSceneObject target,
  }) {
    final targetId = target.elementId;
    if (targetId == null) {
      return scene;
    }
    final deletingWall = target.kindKey == 'wall';
    final updatedObjects = scene.objects.where((object) {
      if (object.elementId == targetId) {
        return false;
      }
      if (deletingWall) {
        final hostId = RenderSceneWallMetrics.toInt(
          object.metadata['host_wall_id'] ?? object.metadata['hostWallId'],
        );
        if (hostId == targetId) {
          return false;
        }
      }
      return true;
    }).toList(growable: false);
    return scene.copyWith(objects: updatedObjects);
  }

  /// Computes immediate connected neighbour wall axis updates for rubber-band
  /// join previews before committing through the native engine.
  static Map<int, ({RenderScenePoint start, RenderScenePoint end})>
      wallAxisUpdatesForJoin({
    required RenderScene scene,
    required RenderSceneObject wall,
    required RenderScenePoint start,
    required RenderScenePoint end,
    double toleranceMeters = 0.35,
  }) {
    final wallId = wall.elementId;
    if (wall.kindKey != 'wall' || wallId == null) {
      return const <int, ({RenderScenePoint start, RenderScenePoint end})>{};
    }
    final originalStart = wallStartPoint(wall);
    final originalEnd = wallEndPoint(wall);
    if (originalStart == null || originalEnd == null) {
      return const <int, ({RenderScenePoint start, RenderScenePoint end})>{};
    }
    final updates = <int, ({RenderScenePoint start, RenderScenePoint end})>{
      wallId: (start: start, end: end),
    };
    final startDelta = start - originalStart;
    final endDelta = end - originalEnd;
    final startMoved = startDelta.x.abs() > 1e-6 || startDelta.y.abs() > 1e-6;
    final endMoved = endDelta.x.abs() > 1e-6 || endDelta.y.abs() > 1e-6;
    if (!startMoved && !endMoved) {
      return updates;
    }

    final isRigidTranslation = (startDelta.x - endDelta.x).abs() <= 1e-6 &&
        (startDelta.y - endDelta.y).abs() <= 1e-6;

    for (final other in scene.objects) {
      final otherId = other.elementId;
      if (other.kindKey != 'wall' || otherId == null || otherId == wallId) {
        continue;
      }
      final otherStart = wallStartPoint(other);
      final otherEnd = wallEndPoint(other);
      if (otherStart == null || otherEnd == null) continue;
      var nextStart = otherStart;
      var nextEnd = otherEnd;
      var changed = false;

      if (isRigidTranslation) {
        final startAtCorner =
            _samePoint2(otherStart, originalStart, toleranceMeters) ||
            _samePoint2(otherStart, originalEnd, toleranceMeters);
        final endAtCorner =
            _samePoint2(otherEnd, originalStart, toleranceMeters) ||
            _samePoint2(otherEnd, originalEnd, toleranceMeters);

        if (startAtCorner && !endAtCorner) {
          final intersection =
              _planLineIntersection(otherEnd, otherStart, start, end);
          if (intersection != null) {
            final origVx = otherStart.x - otherEnd.x;
            final origVy = otherStart.y - otherEnd.y;
            final newVx = intersection.x - otherEnd.x;
            final newVy = intersection.y - otherEnd.y;
            final dot = origVx * newVx + origVy * newVy;
            final newLen = math.sqrt(newVx * newVx + newVy * newVy);
            nextStart = (dot > 1e-6 && newLen >= 0.15)
                ? intersection
                : (otherStart + startDelta);
          } else {
            nextStart = otherStart + startDelta;
          }
          changed = true;
        } else if (endAtCorner && !startAtCorner) {
          final intersection =
              _planLineIntersection(otherStart, otherEnd, start, end);
          if (intersection != null) {
            final origVx = otherEnd.x - otherStart.x;
            final origVy = otherEnd.y - otherStart.y;
            final newVx = intersection.x - otherStart.x;
            final newVy = intersection.y - otherStart.y;
            final dot = origVx * newVx + origVy * newVy;
            final newLen = math.sqrt(newVx * newVx + newVy * newVy);
            nextEnd = (dot > 1e-6 && newLen >= 0.15)
                ? intersection
                : (otherEnd + startDelta);
          } else {
            nextEnd = otherEnd + startDelta;
          }
          changed = true;
        }

        if (!changed) {
          final intersection = _planLineIntersection(
            originalStart,
            originalEnd,
            otherStart,
            otherEnd,
          );
          if (intersection != null &&
              _pointOnPlanSegment(intersection, originalStart, originalEnd,
                  toleranceMeters: toleranceMeters) &&
              _pointOnPlanSegment(intersection, otherStart, otherEnd,
                  toleranceMeters: toleranceMeters)) {
            final startAtJoin = _samePoint2(
              otherStart,
              intersection,
              toleranceMeters,
            );
            final endAtJoin = _samePoint2(
              otherEnd,
              intersection,
              toleranceMeters,
            );
            final newIntersection =
                _planLineIntersection(otherStart, otherEnd, start, end);
            if (startAtJoin && !endAtJoin) {
              nextStart = newIntersection ?? (otherStart + startDelta);
              changed = true;
            } else if (endAtJoin && !startAtJoin) {
              nextEnd = newIntersection ?? (otherEnd + startDelta);
              changed = true;
            }
          }
        }
      } else {
        if (startMoved) {
          if (_samePoint2(otherStart, originalStart, toleranceMeters)) {
            nextStart = start;
            changed = true;
          }
          if (_samePoint2(otherEnd, originalStart, toleranceMeters)) {
            nextEnd = start;
            changed = true;
          }
        }
        if (endMoved) {
          if (_samePoint2(otherStart, originalEnd, toleranceMeters)) {
            nextStart = end;
            changed = true;
          }
          if (_samePoint2(otherEnd, originalEnd, toleranceMeters)) {
            nextEnd = end;
            changed = true;
          }
        }

        if (!changed) {
          final origDx = originalEnd.x - originalStart.x;
          final origDy = originalEnd.y - originalStart.y;
          final origLenSq = origDx * origDx + origDy * origDy;
          if (origLenSq > 1e-6) {
            final intersection = _planLineIntersection(
              originalStart,
              originalEnd,
              otherStart,
              otherEnd,
            );
            if (intersection != null &&
                _pointOnPlanSegment(intersection, originalStart, originalEnd,
                    toleranceMeters: toleranceMeters)) {
              final startAtJoin = _samePoint2(
                otherStart,
                intersection,
                toleranceMeters,
              );
              final endAtJoin = _samePoint2(
                otherEnd,
                intersection,
                toleranceMeters,
              );
              final newIntersection =
                  _planLineIntersection(otherStart, otherEnd, start, end);
              final resolvedJoin = (newIntersection != null &&
                      _pointOnPlanSegment(newIntersection, start, end,
                          toleranceMeters: toleranceMeters))
                  ? newIntersection
                  : (_pointOnPlanSegment(intersection, start, end,
                          toleranceMeters: toleranceMeters)
                      ? intersection
                      : null);
              if (resolvedJoin != null) {
                if (startAtJoin && !endAtJoin) {
                  nextStart = resolvedJoin;
                  changed = true;
                } else if (endAtJoin && !startAtJoin) {
                  nextEnd = resolvedJoin;
                  changed = true;
                }
              }
            }
          }
        }
      }

      if (changed) {
        updates[otherId] = (start: nextStart, end: nextEnd);
      }
    }
    return updates;
  }
}

double _polylineLength(List<RenderScenePoint> points) {
  var length = 0.0;
  for (var index = 1; index < points.length; index += 1) {
    length += points[index - 1].distanceTo(points[index]);
  }
  return length;
}

double _dot(RenderScenePoint a, RenderScenePoint b) =>
    a.x * b.x + a.y * b.y + a.z * b.z;

RenderScenePoint _unit3(RenderScenePoint v) {
  final mag = math.sqrt(_dot(v, v));
  if (mag <= 1e-12) return RenderScenePoint.zero();
  return v.scale(1.0 / mag);
}

bool _samePoint2(
  RenderScenePoint a,
  RenderScenePoint b,
  double toleranceMeters,
) =>
    (a.x - b.x).abs() <= toleranceMeters &&
    (a.y - b.y).abs() <= toleranceMeters;

bool _samePlanPoint(
  RenderScenePoint a,
  RenderScenePoint b,
  double toleranceMeters,
) =>
    _samePoint2(a, b, toleranceMeters);

double _planDistance2(RenderScenePoint first, RenderScenePoint second) {
  final dx = first.x - second.x;
  final dy = first.y - second.y;
  return math.sqrt(dx * dx + dy * dy);
}

double _polygonArea2d(List<RenderScenePoint> polygon) {
  if (polygon.length < 3) {
    return 0.0;
  }
  var twiceArea = 0.0;
  for (var i = 0; i < polygon.length; i += 1) {
    final a = polygon[i];
    final b = polygon[(i + 1) % polygon.length];
    twiceArea += a.x * b.y - b.x * a.y;
  }
  return twiceArea * 0.5;
}

RenderScenePoint? _planLineIntersection(
  RenderScenePoint firstStart,
  RenderScenePoint firstEnd,
  RenderScenePoint secondStart,
  RenderScenePoint secondEnd,
) {
  final firstDelta = firstEnd - firstStart;
  final secondDelta = secondEnd - secondStart;
  final denominator =
      firstDelta.x * secondDelta.y - firstDelta.y * secondDelta.x;
  if (denominator.abs() <= 1e-9) return null;
  final offset = secondStart - firstStart;
  final t = (offset.x * secondDelta.y - offset.y * secondDelta.x) / denominator;
  return RenderScenePoint(
    x: firstStart.x + firstDelta.x * t,
    y: firstStart.y + firstDelta.y * t,
    z: firstStart.z,
  );
}

bool _pointOnPlanSegment(
  RenderScenePoint point,
  RenderScenePoint start,
  RenderScenePoint end, {
  required double toleranceMeters,
}) {
  return point.x >= math.min(start.x, end.x) - toleranceMeters &&
      point.x <= math.max(start.x, end.x) + toleranceMeters &&
      point.y >= math.min(start.y, end.y) - toleranceMeters &&
      point.y <= math.max(start.y, end.y) + toleranceMeters;
}

double? _projectOffsetAlongWall(
  RenderSceneWallAxisGeometry wall,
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
      final dx = projected.x - point.x;
      final dy = projected.y - point.y;
      final distance = math.sqrt(dx * dx + dy * dy);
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

RenderScenePoint _pointAlongWall(
  RenderSceneWallAxisGeometry wall,
  double offset,
) {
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

RenderScenePoint _wallTangentAtOffset(
  RenderSceneWallAxisGeometry wall,
  double offset,
) {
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

double _distanceToPlanSegment(
  RenderScenePoint point,
  RenderScenePoint start,
  RenderScenePoint end,
) {
  final axis = end - start;
  final lengthSquared = axis.x * axis.x + axis.y * axis.y;
  if (lengthSquared <= 1e-12) {
    return point.distanceTo(start);
  }
  final toPoint = point - start;
  final t = ((toPoint.x * axis.x) + (toPoint.y * axis.y)) / lengthSquared;
  final clamped = t.clamp(0.0, 1.0);
  final projected = start + axis.scale(clamped);
  return point.distanceTo(projected);
}
