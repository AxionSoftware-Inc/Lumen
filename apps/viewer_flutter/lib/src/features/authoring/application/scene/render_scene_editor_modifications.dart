part of 'render_scene_editor.dart';

/// Scene modification operations including wall geometry, opening movement,
/// deletion, and automatic room surface synchronization.
class RenderSceneModifications {
  static RenderScene deleteObject({
    required RenderScene scene,
    required RenderSceneObject target,
  }) {
    final targetId = target.elementId;
    if (targetId == null) {
      return scene;
    }

    final isWall = target.kindKey == 'wall';
    final isOpening = target.kindKey == 'door' || target.kindKey == 'window';

    // Fast and safe path: deleting non-wall/non-opening elements (e.g. ground plane,
    // site, furniture, fixtures, columns) should never rebuild walls, alter wall
    // elevations across storeys, or wipe detected rooms.
    if (!isWall && !isOpening) {
      final updatedObjects = scene.objects
          .where((o) => o.elementId != targetId)
          .toList(growable: false);
      return scene.copyWith(objects: updatedObjects);
    }

    final map = _sceneMap(scene);
    final objects = _objectsFromSceneMap(map);
    final affectedWallIds = <int>{};
    if (target.kindKey == 'door' || target.kindKey == 'window') {
      final hostWallId = _toInt(
        target.metadata['host_wall_id'] ?? target.metadata['hostWallId'],
      );
      if (hostWallId != null) {
        affectedWallIds.add(hostWallId);
      }
    }
    objects.removeWhere((object) {
      final objectId =
          _toInt(object['element_id']) ?? _toInt(object['elementId']);
      if (objectId == targetId) {
        return true;
      }
      if (target.kindKey == 'wall') {
        final metadata = object['metadata'];
        if (metadata is Map) {
          final hostId =
              _toInt(metadata['host_wall_id'] ?? metadata['hostWallId']);
          if (hostId == targetId) {
            return true;
          }
        }
      }
      return false;
    });
    _rebuildAllWallObjects(objects);
    _rebuildDetectedRooms(objects);
    map['objects'] = objects;
    return _parseSceneMap(map, source: '${scene.source} - ${target.kind}');
  }

  static RenderScene setWallAxis({
    required RenderScene scene,
    required RenderSceneObject wall,
    required RenderScenePoint start,
    required RenderScenePoint end,
  }) {
    if (wall.kindKey != 'wall') {
      return scene;
    }
    if (!start.isFinite || !end.isFinite || start.distanceTo(end) < 1e-6) {
      return scene;
    }

    final map = _sceneMap(scene);
    final objects = _objectsFromSceneMap(map);
    final wallId = wall.elementId;
    if (wallId == null) {
      return scene;
    }
    final originalGeometry = _wallGeometry(wall);
    if (originalGeometry == null) {
      return scene;
    }
    final updates = wallAxisUpdatesForJoin(
      scene: scene,
      wall: wall,
      start: start,
      end: end,
    );

    for (var index = 0; index < objects.length; index += 1) {
      final objectId = _toInt(objects[index]['element_id']) ??
          _toInt(objects[index]['elementId']);
      final kind = (objects[index]['kind']?.toString() ?? '').toLowerCase();
      if (objectId == null || kind != 'wall') {
        continue;
      }
      final geometry = _wallGeometryFromMap(objects[index]);
      final metadataMap = objects[index]['metadata'] is Map
          ? objects[index]['metadata'] as Map
          : null;
      final boundsMap = objects[index]['bounds'] is Map
          ? objects[index]['bounds'] as Map
          : null;
      Map? boundsMax;
      final rawBoundsMax = boundsMap == null ? null : boundsMap['max'];
      if (rawBoundsMax is Map) {
        boundsMax = rawBoundsMax;
      }
      final heightMeters = _toDouble(metadataMap?['height_meters']) ??
          _toDouble(boundsMax?['z']) ??
          RenderSceneEditor.defaultWallHeightMeters;
      final thicknessMeters =
          geometry?.thickness ?? RenderSceneEditor.defaultWallThicknessMeters;
      final levelId = _toInt(objects[index]['level_id']) ??
          _toInt(objects[index]['levelId']);
      final nextGeometry = updates[objectId];
      if (nextGeometry == null) {
        continue;
      }
      objects[index] = _buildWallObject(
        elementId: objectId,
        start: nextGeometry.start,
        end: nextGeometry.end,
        heightMeters: heightMeters,
        thicknessMeters: thicknessMeters,
        levelId: levelId,
        metadata: metadataMap == null
            ? const <String, Object?>{}
            : Map<String, Object?>.from(metadataMap.cast<String, Object?>()),
        revision: _toInt(objects[index]['revision']) ?? 1,
        materialCategory:
            objects[index]['material_category']?.toString() ?? 'structural',
      );
    }
    _rebuildAllWallObjects(objects);
    _rebuildDetectedRooms(objects);
    map['objects'] = objects;
    return _parseSceneMap(map, source: '${scene.source} ~ wall');
  }

  static RenderScene setCurvedWallGeometry({
    required RenderScene scene,
    required RenderSceneObject wall,
    required WallArcGeometry geometry,
  }) {
    if (wall.kindKey != 'wall' ||
        wall.elementId == null ||
        RenderSceneQueries.wallArcGeometry(wall) == null ||
        !geometry.start.isFinite ||
        !geometry.end.isFinite ||
        !geometry.center.isFinite ||
        !geometry.radiusMeters.isFinite ||
        geometry.radiusMeters <= 1e-6 ||
        !geometry.sweepRadians.isFinite ||
        geometry.sweepRadians.abs() <= 1e-6 ||
        geometry.sweepRadians.abs() > 2.0 * math.pi + 1e-6) {
      return scene;
    }

    final map = _sceneMap(scene);
    final objects = _objectsFromSceneMap(map);
    final wallId = wall.elementId!;
    final startAngle = math.atan2(
      geometry.start.y - geometry.center.y,
      geometry.start.x - geometry.center.x,
    );
    for (var index = 0; index < objects.length; index += 1) {
      final objectId = _toInt(objects[index]['element_id']) ??
          _toInt(objects[index]['elementId']);
      final kind = (objects[index]['kind']?.toString() ?? '').toLowerCase();
      if (objectId != wallId || kind != 'wall') continue;
      final metadata = objects[index]['metadata'] is Map
          ? Map<String, Object?>.from(
              (objects[index]['metadata'] as Map).cast<String, Object?>(),
            )
          : <String, Object?>{};
      final bounds = RenderSceneBounds.fromJson(objects[index]['bounds']);
      final heightMeters = _toDouble(metadata['height_meters']) ??
          (bounds == null ? null : bounds.max.z - bounds.min.z) ??
          RenderSceneEditor.defaultWallHeightMeters;
      final thicknessMeters = _wallGeometryFromMap(objects[index])?.thickness ??
          RenderSceneEditor.defaultWallThicknessMeters;
      final levelId = _toInt(objects[index]['level_id']) ??
          _toInt(objects[index]['levelId']);
      objects[index] = _buildCurvedWallObject(
        elementId: wallId,
        start: geometry.start,
        end: geometry.end,
        center: geometry.center,
        radiusMeters: geometry.radiusMeters,
        startAngleRadians: startAngle,
        sweepRadians: geometry.sweepRadians,
        heightMeters: heightMeters,
        thicknessMeters: thicknessMeters,
        levelId: levelId,
        metadata: metadata,
        revision: _toInt(objects[index]['revision']) ?? 1,
        materialCategory:
            objects[index]['material_category']?.toString() ?? 'structural',
      );
      break;
    }
    _rebuildAllWallObjects(objects);
    _rebuildDetectedRooms(objects);
    map['objects'] = objects;
    return _parseSceneMap(map, source: '${scene.source} ~ curved wall');
  }

  /// Returns the selected wall axis and, for a rigid body translation, only
  /// Returns the selected wall axis and, for rigid moves or endpoint drags,
  /// the immediately connected wall endpoints that stretch/shorten with it.
  ///
  /// Only immediate direct neighbours are adjusted. The graph is never
  /// recursively walked, preventing runaway whole-storey shifts while keeping
  /// Revit-style responsive corner joins.
  static Map<int, ({RenderScenePoint start, RenderScenePoint end})>
      wallAxisUpdatesForJoin({
    required RenderScene scene,
    required RenderSceneObject wall,
    required RenderScenePoint start,
    required RenderScenePoint end,
    // Native scenes carry exact semantic axes. Allow up to 0.35m tolerance
    // to match core joined_endpoint_tolerance_meters and handle thick walls
    // while still limiting propagation to immediate neighbours.
    double toleranceMeters = 0.35,
  }) {
    final wallId = wall.elementId;
    if (wall.kindKey != 'wall' || wallId == null) {
      return const <int, ({RenderScenePoint start, RenderScenePoint end})>{};
    }
    final originalStart = RenderSceneQueries.wallStartPoint(wall);
    final originalEnd = RenderSceneQueries.wallEndPoint(wall);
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
      if (other.kindKey != 'wall' ||
          otherId == null ||
          otherId == wallId) {
        continue;
      }
      final otherStart = RenderSceneQueries.wallStartPoint(other);
      final otherEnd = RenderSceneQueries.wallEndPoint(other);
      if (otherStart == null || otherEnd == null) continue;
      var nextStart = otherStart;
      var nextEnd = otherEnd;
      var changed = false;

      if (isRigidTranslation) {
        // 1. Check corner attachments at start or end of original wall
        final startAtCorner =
            _samePoint2(otherStart, originalStart, toleranceMeters) ||
            _samePoint2(otherStart, originalEnd, toleranceMeters);
        final endAtCorner =
            _samePoint2(otherEnd, originalStart, toleranceMeters) ||
            _samePoint2(otherEnd, originalEnd, toleranceMeters);

        if (startAtCorner && !endAtCorner) {
          // Project along other's axis to intersect the moved wall line
          final intersection =
              _planLineIntersection(otherEnd, otherStart, start, end);
          if (intersection != null) {
            final origVx = otherStart.x - otherEnd.x;
            final origVy = otherStart.y - otherEnd.y;
            final newVx = intersection.x - otherEnd.x;
            final newVy = intersection.y - otherEnd.y;
            final dot = origVx * newVx + origVy * newVy;
            final newLen = math.sqrt(newVx * newVx + newVy * newVy);
            if (dot > 1e-6 && newLen >= 0.15) {
              nextStart = intersection;
            } else {
              nextStart = otherStart + startDelta;
            }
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
            if (dot > 1e-6 && newLen >= 0.15) {
              nextEnd = intersection;
            } else {
              nextEnd = otherEnd + startDelta;
            }
          } else {
            nextEnd = otherEnd + startDelta;
          }
          changed = true;
        }

        // 2. An immediately attached T branch has its endpoint on the selected
        // wall's middle, not on either selected endpoint.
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
        // Endpoint-handle edit: directly attached corners move with the dragged endpoint.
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

        // T branch attached along the body of the moved wall:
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
              // A T branch attached along the body of the wall stays at its fixed
              // physical position on the wall segment if the wall still spans that point.
              // If the wall was rotated or redirected, extend/trim the branch along its own axis.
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

  static RenderScene moveOpening({
    required RenderScene scene,
    required RenderSceneObject opening,
    required double offsetMeters,
  }) {
    if (opening.kindKey != 'door' && opening.kindKey != 'window') {
      return scene;
    }

    final openingId = opening.elementId;
    if (openingId == null) {
      return scene;
    }
    final map = _sceneMap(scene);
    final objects = _objectsFromSceneMap(map);
    for (final object in objects) {
      final objectId =
          _toInt(object['element_id']) ?? _toInt(object['elementId']);
      if (objectId != openingId) {
        continue;
      }
      final metadata = object['metadata'] is Map
          ? Map<String, Object?>.from(
              (object['metadata'] as Map).cast<String, Object?>())
          : <String, Object?>{};
      metadata['offset_meters'] = offsetMeters;
      object['metadata'] = metadata;
      _rebuildAllWallObjects(objects);
      map['objects'] = objects;
      return _parseSceneMap(map, source: '${scene.source} ~ opening');
    }
    return scene;
  }

  static RenderScene synchronizeAutoRoomSurfaces({
    required RenderScene scene,
    bool includeFloors = true,
    bool includeCeilings = true,
    double floorThicknessMeters = 0.18,
    double floorTopElevationMeters = 0.0,
    double ceilingThicknessMeters = 0.05,
    double ceilingHeightMeters = 3.0,
  }) {
    final map = _sceneMap(scene);
    final objects = _objectsFromSceneMap(map);
    objects.removeWhere((object) {
      final kind = (object['kind']?.toString() ?? '').toLowerCase();
      if (kind != 'floor' && kind != 'ceiling') {
        return false;
      }
      final metadata = object['metadata'];
      if (metadata is! Map) {
        return false;
      }
      return metadata['auto_generated_from_room'] == true;
    });

    final rooms = objects
        .where((object) =>
            (object['kind']?.toString() ?? '').toLowerCase() == 'room')
        .map(
          (object) => RenderSceneObject.fromJson(
            object,
            <String>[],
            <String>[],
          ),
        )
        .whereType<RenderSceneObject>()
        .toList(growable: false);
    final baseScene = _parseSceneMap(map, source: scene.source);
    var nextScene = baseScene;
    for (final room in rooms) {
      if (includeFloors) {
        nextScene = RenderSceneEditor.addFloorForRoom(
          scene: nextScene,
          room: room,
          thicknessMeters: floorThicknessMeters,
          topElevationMeters: room.bounds.min.z + floorTopElevationMeters,
        );
      }
      if (includeCeilings) {
        nextScene = RenderSceneEditor.addCeilingForRoom(
          scene: nextScene,
          room: room,
          thicknessMeters: ceilingThicknessMeters,
          heightMeters: ceilingHeightMeters,
        );
      }
    }

    final nextMap = _sceneMap(nextScene);
    final nextObjects = _objectsFromSceneMap(nextMap);
    for (final object in nextObjects) {
      final kind = (object['kind']?.toString() ?? '').toLowerCase();
      if (kind != 'floor' && kind != 'ceiling') {
        continue;
      }
      final metadata = object['metadata'] is Map
          ? Map<String, Object?>.from(
              (object['metadata'] as Map).cast<String, Object?>())
          : <String, Object?>{};
      if (metadata.containsKey('source_room_id')) {
        metadata['auto_generated_from_room'] = true;
        object['metadata'] = metadata;
      }
    }
    nextMap['objects'] = nextObjects;
    return _parseSceneMap(nextMap, source: '${scene.source} ~ auto surfaces');
  }
}
