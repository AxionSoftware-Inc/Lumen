part of '../legacy_render_scene_editor.dart';

RenderScene _setElementLevelLock({
    required RenderScene scene,
    required RenderSceneObject object,
    required bool locked,
  }) {
    final elementId = object.elementId;
    if (elementId == null) {
      return scene;
    }
    final map = _sceneMap(scene);
    final objects = _objectsFromSceneMap(map);
    for (final entry in objects) {
      final objectId =
          _toInt(entry['element_id']) ?? _toInt(entry['elementId']);
      if (objectId != elementId) {
        continue;
      }
      final metadata = entry['metadata'] is Map
          ? Map<String, Object?>.from(
              (entry['metadata'] as Map).cast<String, Object?>())
          : <String, Object?>{};
      metadata['level_locked'] = locked;
      entry['metadata'] = metadata;
      break;
    }
    map['objects'] = objects;
    return _parseSceneMap(map, source: '${scene.source} ~ level lock');
  }

RenderScene _setLevelElevation({
    required RenderScene scene,
    required int levelId,
    required double elevationMeters,
  }) {
    final level = scene.levelById(levelId);
    if (level == null) {
      return scene;
    }
    final delta = elevationMeters - level.elevationMeters;
    if (!delta.isFinite || delta.abs() <= 1e-9) {
      return scene;
    }

    final map = _sceneMap(scene);
    final levels = _levelsFromSceneMap(map);
    if (!RenderSceneLevelBinding.canUseElevation(
      levels: levels,
      targetLevelId: levelId,
      elevationMeters: elevationMeters,
    )) {
      return scene;
    }
    final elevations = <int, double>{
      for (final entry in levels)
        if (RenderSceneLevelBinding.levelId(entry) != null)
          RenderSceneLevelBinding.levelId(entry)!:
              RenderSceneLevelBinding.levelElevation(entry),
    };
    elevations[levelId] = elevationMeters;
    final initialObjects = _objectsFromSceneMap(map);
    for (final object in initialObjects) {
      final metadata = RenderSceneLevelBinding.metadataOf(object);
      if (RenderSceneLevelBinding.kindKey(object) == 'wall' &&
          (metadata['height_mode']?.toString().toLowerCase() == 'toplevel' ||
              RenderSceneLevelBinding.toInt(metadata['top_level_id']) !=
                  null)) {
        final baseId =
            RenderSceneLevelBinding.toInt(metadata['base_level_id']) ??
                RenderSceneLevelBinding.levelId(object);
        final topId = RenderSceneLevelBinding.toInt(metadata['top_level_id']);
        if (baseId != null &&
            topId != null &&
            elevations.containsKey(baseId) &&
            elevations.containsKey(topId)) {
          final baseOffset = RenderSceneLevelBinding.toDouble(
                metadata['base_offset_meters'],
              ) ??
              0.0;
          final topOffset = RenderSceneLevelBinding.toDouble(
                metadata['top_offset_meters'],
              ) ??
              0.0;
          if (elevations[topId]! + topOffset <=
              elevations[baseId]! + baseOffset + 1e-6) {
            return scene;
          }
        }
      }
      if (RenderSceneLevelBinding.kindKey(object) == 'stair') {
        final baseId =
            RenderSceneLevelBinding.toInt(metadata['base_level_id']) ??
                RenderSceneLevelBinding.levelId(object);
        final topId = RenderSceneLevelBinding.toInt(metadata['top_level_id']);
        if (baseId != null &&
            topId != null &&
            topId != baseId &&
            elevations.containsKey(baseId) &&
            elevations.containsKey(topId) &&
            elevations[topId]! <= elevations[baseId]! + 1e-6) {
          return scene;
        }
      }
    }
    for (final entry in levels) {
      final entryLevelId =
          _toInt(entry['level_id']) ?? _toInt(entry['levelId']);
      if (entryLevelId == levelId) {
        entry['elevation_meters'] = elevationMeters;
        break;
      }
    }
    map['levels'] = levels;

    final objects = _objectsFromSceneMap(map);
    RenderSceneLevelBinding.normalizeObjects(objects, levels);
    final wallBaseLevelById = <int, int>{
      for (final wall in objects)
        if (RenderSceneLevelBinding.kindKey(wall) == 'wall')
          if ((_toInt(wall['element_id']) ?? _toInt(wall['elementId'])) != null)
            (_toInt(wall['element_id']) ?? _toInt(wall['elementId']))!:
                _toInt((wall['metadata'] as Map?)?['base_level_id']) ??
                    _toInt(wall['level_id']) ??
                    0,
    };
    final hostBaseLevelByOpeningId = <int, int>{
      for (final opening in objects)
        if (<String>{'door', 'window'}.contains(
          (opening['kind']?.toString() ?? '').toLowerCase(),
        ))
          if ((_toInt(opening['element_id']) ?? _toInt(opening['elementId'])) !=
              null)
            (_toInt(opening['element_id']) ??
                _toInt(opening['elementId']))!: wallBaseLevelById[
                    _toInt((opening['metadata'] as Map?)?['host_wall_id'])] ??
                0,
    };
    for (var index = 0; index < objects.length; index += 1) {
      final object = objects[index];
      final objectLevelId =
          _toInt(object['level_id']) ?? _toInt(object['levelId']);
      final parsedObject = RenderSceneObject.fromJson(
        object,
        <String>[],
        <String>[],
      );

      final kind = RenderSceneLevelBinding.kindKey(object);
      if (kind == 'wall') {
        if (!RenderSceneLevelBinding.isLevelLocked(object)) {
          continue;
        }
        final geometry = _wallGeometryFromMap(object);
        if (geometry == null) {
          continue;
        }
        final metadataMap =
            object['metadata'] is Map ? object['metadata'] as Map : null;
        final baseLevelId =
            _toInt(metadataMap?['base_level_id']) ?? objectLevelId;
        final topLevelId = _toInt(metadataMap?['top_level_id']) ?? 0;
        if (baseLevelId != levelId && topLevelId != levelId) {
          continue;
        }
        var heightMeters =
            _toDouble(metadataMap?['height_meters']) ?? RenderSceneEditor.defaultWallHeightMeters;
        // Base follows its level. Top-level walls retain an absolute top when
        // only the base moves, and resize when only the top moves.
        final baseDelta = baseLevelId == levelId ? delta : 0.0;
        if (topLevelId == levelId) {
          heightMeters += delta;
        }
        if (baseLevelId == levelId && topLevelId != levelId) {
          heightMeters -= delta;
        }
        heightMeters = math.max(0.01, heightMeters);
        final thicknessMeters = geometry.thickness.isFinite
            ? geometry.thickness
            : RenderSceneEditor.defaultWallThicknessMeters;
        final shiftedStart = RenderScenePoint(
          x: geometry.start.x,
          y: geometry.start.y,
          z: geometry.start.z + baseDelta,
        );
        final shiftedEnd = RenderScenePoint(
          x: geometry.end.x,
          y: geometry.end.y,
          z: geometry.end.z + baseDelta,
        );
        final rebuilt = _buildWallObject(
          elementId: parsedObject.elementId ?? 0,
          start: shiftedStart,
          end: shiftedEnd,
          heightMeters: heightMeters,
          thicknessMeters: thicknessMeters,
          levelId: baseLevelId,
          metadata: <String, Object?>{
            if (metadataMap != null)
              ...Map<String, Object?>.from(metadataMap.cast<String, Object?>()),
            'base_level_id': baseLevelId,
            if (topLevelId != 0) 'top_level_id': topLevelId,
            if (topLevelId != 0) 'height_mode': 'TopLevel',
            if (topLevelId == 0) 'height_mode': 'Unconnected',
          },
          revision: _toInt(object['revision']) ?? parsedObject.revision,
          materialCategory: object['material_category']?.toString() ??
              parsedObject.materialCategory,
        );
        objects[index] = rebuilt;
        continue;
      }

      if (objectLevelId != levelId ||
          !RenderSceneLevelBinding.isLevelLocked(object)) {
        continue;
      }

      if (kind == 'door' || kind == 'window') {
        final id = parsedObject.elementId;
        if (id != null && hostBaseLevelByOpeningId[id] == levelId) {
          _shiftObjectZInPlace(object, delta);
        }
        continue;
      }
      if (kind == 'room') {
        continue;
      }

      _shiftObjectZInPlace(object, delta);
    }

    _rebuildAllWallObjects(objects);
    _rebuildDetectedRooms(objects);
    map['objects'] = objects;
    return _parseSceneMap(map, source: '${scene.source} ~ level');
  }

RenderScene _createLevel({
    required RenderScene scene,
    required String name,
    required double elevationMeters,
    double defaultWallHeightMeters = RenderSceneEditor.defaultWallHeightMeters,
  }) {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      return scene;
    }
    if (!elevationMeters.isFinite ||
        !defaultWallHeightMeters.isFinite ||
        defaultWallHeightMeters <= 0.0) {
      return scene;
    }
    final map = _sceneMap(scene);
    final levels = _levelsFromSceneMap(map);
    final nextLevelId = _nextLevelId(levels);
    if (!RenderSceneLevelBinding.canUseElevation(
      levels: levels,
      targetLevelId: nextLevelId,
      elevationMeters: elevationMeters,
    )) {
      return scene;
    }
    levels.add(
      <String, Object?>{
        'level_id': nextLevelId,
        'name': trimmedName,
        'elevation_meters': elevationMeters,
        'default_wall_height_meters': defaultWallHeightMeters,
      },
    );
    levels.sort(
      (a, b) => (_toDouble(a['elevation_meters']) ?? 0.0)
          .compareTo(_toDouble(b['elevation_meters']) ?? 0.0),
    );
    map['levels'] = levels;
    return _parseSceneMap(map, source: '${scene.source} + level');
  }

RenderScene _setElementLevel({
  required RenderScene scene,
  required RenderSceneObject object,
  required int targetLevelId,
}) {
  final elementId = object.elementId;
  if (elementId == null) return scene;
  final currentLevelId = object.levelId;
  if (currentLevelId == targetLevelId) return scene;

  final oldElevation = scene.levelById(currentLevelId)?.elevationMeters ?? 0.0;
  final newElevation = scene.levelById(targetLevelId)?.elevationMeters ?? 0.0;
  final deltaZ = newElevation - oldElevation;

  final map = _sceneMap(scene);
  final objects = _objectsFromSceneMap(map);
  for (final entry in objects) {
    final id = _toInt(entry['element_id']) ?? _toInt(entry['elementId']);
    if (id != elementId) continue;

    entry['level_id'] = targetLevelId;
    final metadata = entry['metadata'] is Map
        ? Map<String, Object?>.from(
            (entry['metadata'] as Map).cast<String, Object?>())
        : <String, Object?>{};
    metadata['base_level_id'] = targetLevelId.toString();
    entry['metadata'] = metadata;

    if (deltaZ.abs() > 1e-6) {
      _shiftObjectZInPlace(entry, deltaZ);
    }
    break;
  }
  map['objects'] = objects;
  return _parseSceneMap(map, source: '${scene.source} ~ set element level');
}

