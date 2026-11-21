import 'dart:convert';
import 'dart:math' as math;

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/assemblies/wall_type_catalog.dart';
import '../../../../core/domain/elements/bim_element_kind_catalog.dart';
import '../geometry/surface_authoring_geometry.dart';
import '../geometry/wall_authoring_geometry.dart';
import 'render_scene_ground_helper.dart';
import 'render_scene_level_binding.dart';

part 'render_scene_editor_scene_helpers.dart';
part 'render_scene_editor_support.dart';
part 'render_scene_editor_geometry.dart';
part 'render_scene_editor_authoring_helpers.dart';
part 'render_scene_editor_authoring_openings.dart';
part 'render_scene_editor_authoring_walls.dart';
part 'render_scene_editor_authoring_rooms.dart';
part 'render_scene_editor_authoring_levels.dart';
part 'render_scene_editor_authoring_surfaces.dart';
part 'render_scene_editor_queries.dart';
part 'render_scene_editor_modifications.dart';

class RenderSceneEditor {
  const RenderSceneEditor._();

  static const double defaultWallThicknessMeters = 0.30;
  static const double defaultWallHeightMeters = 3.0;

  static List<RenderSceneLevel> levels(RenderScene scene) => scene.levels;

  static List<RenderSceneSection> sections(RenderScene scene) => scene.sections;

  static RenderScene addSection({
    required RenderScene scene,
    required RenderSceneSection section,
  }) {
    final baseSections = scene.sections.isNotEmpty
        ? scene.sections
        : <RenderSceneSection>[
            RenderSceneSection(
              name: 'Section A',
              start: RenderScenePoint(
                x: scene.bounds.min.x - 1.0,
                y: (scene.bounds.min.y + scene.bounds.max.y) * 0.5,
                z: 0,
              ),
              end: RenderScenePoint(
                x: scene.bounds.max.x + 1.0,
                y: (scene.bounds.min.y + scene.bounds.max.y) * 0.5,
                z: 0,
              ),
            ),
            RenderSceneSection(
              name: 'Section B',
              start: RenderScenePoint(
                x: (scene.bounds.min.x + scene.bounds.max.x) * 0.5,
                y: scene.bounds.min.y - 1.0,
                z: 0,
              ),
              end: RenderScenePoint(
                x: (scene.bounds.min.x + scene.bounds.max.x) * 0.5,
                y: scene.bounds.max.y + 1.0,
                z: 0,
              ),
            ),
          ];
    final nextSections = List<RenderSceneSection>.from(baseSections);
    final existingIndex =
        nextSections.indexWhere((item) => item.name == section.name);
    if (existingIndex >= 0) {
      nextSections[existingIndex] = section;
    } else {
      nextSections.add(section);
    }
    return scene.copyWith(sections: nextSections);
  }

  static RenderScene removeSection({
    required RenderScene scene,
    required String sectionName,
  }) {
    final baseSections = scene.sections.isNotEmpty
        ? scene.sections
        : <RenderSceneSection>[
            RenderSceneSection(
              name: 'Section A',
              start: RenderScenePoint(
                x: scene.bounds.min.x - 1.0,
                y: (scene.bounds.min.y + scene.bounds.max.y) * 0.5,
                z: 0,
              ),
              end: RenderScenePoint(
                x: scene.bounds.max.x + 1.0,
                y: (scene.bounds.min.y + scene.bounds.max.y) * 0.5,
                z: 0,
              ),
            ),
            RenderSceneSection(
              name: 'Section B',
              start: RenderScenePoint(
                x: (scene.bounds.min.x + scene.bounds.max.x) * 0.5,
                y: scene.bounds.min.y - 1.0,
                z: 0,
              ),
              end: RenderScenePoint(
                x: (scene.bounds.min.x + scene.bounds.max.x) * 0.5,
                y: scene.bounds.max.y + 1.0,
                z: 0,
              ),
            ),
          ];
    final nextSections = List<RenderSceneSection>.from(baseSections)
      ..removeWhere((item) => item.name == sectionName);
    return scene.copyWith(sections: nextSections);
  }

  static RenderSceneLevel? levelById(RenderScene scene, int? levelId) {
    return scene.levelById(levelId);
  }

  static bool isElementLevelLocked(RenderSceneObject object) {
    final value = object.metadata['level_locked'];
    if (value is bool) {
      return value;
    }
    final descriptor = BimElementKindCatalog.resolve(object.kindKey);
    return descriptor != null &&
        descriptor.isLevelHosted &&
        descriptor.levelLockedByDefault;
  }

  static bool isGlassWall(RenderScene scene, RenderSceneObject wall) {
    return RenderSceneQueries.isGlassWall(scene, wall);
  }

  static RenderScenePoint? wallPointAtOffset(
    RenderSceneObject wall,
    double offsetMeters,
  ) =>
      RenderSceneQueries.wallPointAtOffset(wall, offsetMeters);

  static RenderScenePoint? wallTangentAtOffset(
    RenderSceneObject wall,
    double offsetMeters,
  ) =>
      RenderSceneQueries.wallTangentAtOffset(wall, offsetMeters);

  static RenderScene setElementLevelLock({
    required RenderScene scene,
    required RenderSceneObject object,
    required bool locked,
  }) =>
      _setElementLevelLock(
        scene: scene,
        object: object,
        locked: locked,
      );

  static RenderScene setElementLevel({
    required RenderScene scene,
    required RenderSceneObject object,
    required int targetLevelId,
  }) =>
      _setElementLevel(
        scene: scene,
        object: object,
        targetLevelId: targetLevelId,
      );

  static RenderScene setLevelElevation({
    required RenderScene scene,
    required int levelId,
    required double elevationMeters,
  }) =>
      _setLevelElevation(
        scene: scene,
        levelId: levelId,
        elevationMeters: elevationMeters,
      );

  static RenderScene createLevel({
    required RenderScene scene,
    required String name,
    required double elevationMeters,
    double defaultWallHeightMeters = defaultWallHeightMeters,
  }) =>
      _createLevel(
        scene: scene,
        name: name,
        elevationMeters: elevationMeters,
        defaultWallHeightMeters: defaultWallHeightMeters,
      );
  static RenderScene addWall({
    required RenderScene scene,
    required RenderScenePoint start,
    required RenderScenePoint end,
    double heightMeters = defaultWallHeightMeters,
    double thicknessMeters = defaultWallThicknessMeters,
    int? levelId,
    int? topLevelId,
  }) {
    if (!start.isFinite || !end.isFinite) {
      return scene;
    }

    final length = start.distanceTo(end);
    if (length < 1e-6) {
      return scene;
    }

    final map = _sceneMap(scene);
    final objects = _objectsFromSceneMap(map);
    final nextId = _nextElementId(objects);
    final resolvedLevelId = levelId ?? _primaryLevelId(scene);
    if (resolvedLevelId == null || resolvedLevelId <= 0) {
      return scene;
    }
    final resolvedTopLevelId = topLevelId ??
        RenderSceneLevelBinding.nearestHigherLevelId(
          levels: _levelsFromSceneMap(map),
          baseLevelId: resolvedLevelId,
        );
    final resolvedHeight = heightMeters <= 1e-6
        ? _levelDefaultWallHeightMeters(scene, resolvedLevelId)
        : heightMeters;
    final defaultWallType = scene.wallTypes.firstWhere(
      (type) => type.name == 'Basic Wall',
      orElse: () => scene.wallTypes.isEmpty
          ? const WallTypeDefinition(
              id: 0,
              name: 'Basic Wall',
              category: WallTypeCategory.generic,
              totalThicknessMeters: defaultWallThicknessMeters,
              layers: <WallTypeLayerDefinition>[],
              coreStartLayer: -1,
              coreEndLayer: -1,
            )
          : scene.wallTypes.first,
    );
    final wallObject = _buildWallObject(
      elementId: nextId,
      start: start,
      end: end,
      heightMeters: resolvedHeight,
      thicknessMeters: thicknessMeters,
      levelId: resolvedLevelId,
      metadata: <String, Object?>{
        'base_level_id': resolvedLevelId.toString(),
        if (resolvedTopLevelId != null)
          'top_level_id': resolvedTopLevelId.toString(),
        'height_mode': resolvedTopLevelId == null ? 'Unconnected' : 'TopLevel',
        'level_locked': true,
        'wall_type_id': defaultWallType.id.toString(),
        'wall_type_name': defaultWallType.name,
        'wall_type_category': defaultWallType.categoryLabel,
      },
    );
    objects.add(wallObject);
    _rebuildAllWallObjects(objects);
    _rebuildDetectedRooms(objects);
    map['objects'] = objects;
    return _parseSceneMap(map, source: '${scene.source} + wall');
  }

  static RenderScene addCurvedWall({
    required RenderScene scene,
    required RenderScenePoint start,
    required RenderScenePoint end,
    required RenderScenePoint center,
    required double radiusMeters,
    required double startAngleRadians,
    required double sweepRadians,
    double heightMeters = defaultWallHeightMeters,
    double thicknessMeters = defaultWallThicknessMeters,
    int? levelId,
    int? topLevelId,
  }) {
    if (!start.isFinite ||
        !end.isFinite ||
        !center.isFinite ||
        !radiusMeters.isFinite ||
        radiusMeters <= 1e-6 ||
        !startAngleRadians.isFinite ||
        !sweepRadians.isFinite ||
        sweepRadians.abs() <= 1e-6 ||
        sweepRadians.abs() > 2.0 * math.pi + 1e-6 ||
        heightMeters <= 1e-6 ||
        thicknessMeters <= 1e-6) {
      return scene;
    }
    final resolvedLevelId = levelId ?? _primaryLevelId(scene);
    if (resolvedLevelId == null || resolvedLevelId <= 0) return scene;
    final map = _sceneMap(scene);
    final objects = _objectsFromSceneMap(map);
    final resolvedTopLevelId = topLevelId ??
        RenderSceneLevelBinding.nearestHigherLevelId(
          levels: _levelsFromSceneMap(map),
          baseLevelId: resolvedLevelId,
        );
    final defaultWallType = scene.wallTypes.firstWhere(
      (type) => type.name == 'Basic Wall',
      orElse: () => scene.wallTypes.isEmpty
          ? const WallTypeDefinition(
              id: 0,
              name: 'Basic Wall',
              category: WallTypeCategory.generic,
              totalThicknessMeters: defaultWallThicknessMeters,
              layers: <WallTypeLayerDefinition>[],
              coreStartLayer: -1,
              coreEndLayer: -1,
            )
          : scene.wallTypes.first,
    );
    objects.add(
      _buildCurvedWallObject(
        elementId: _nextElementId(objects),
        start: start,
        end: end,
        center: center,
        radiusMeters: radiusMeters,
        startAngleRadians: startAngleRadians,
        sweepRadians: sweepRadians,
        heightMeters: heightMeters,
        thicknessMeters: thicknessMeters,
        levelId: resolvedLevelId,
        metadata: <String, Object?>{
          'base_level_id': resolvedLevelId.toString(),
          if (resolvedTopLevelId != null)
            'top_level_id': resolvedTopLevelId.toString(),
          'height_mode':
              resolvedTopLevelId == null ? 'Unconnected' : 'TopLevel',
          'wall_type_id': defaultWallType.id.toString(),
          'wall_type_name': defaultWallType.name,
          'wall_type_category': defaultWallType.categoryLabel,
        },
      ),
    );
    _rebuildAllWallObjects(objects);
    _rebuildDetectedRooms(objects);
    map['objects'] = objects;
    return _parseSceneMap(map, source: '${scene.source} + curved wall');
  }

  static RenderScene normalizeSceneGeometry(RenderScene scene) {
    final map = _sceneMap(scene);
    final objects = _objectsFromSceneMap(map);
    if (objects.isEmpty) {
      return scene;
    }
    RenderSceneLevelBinding.normalizeObjects(objects, _levelsFromSceneMap(map));
    // RenderScene from the native engine already contains the authoritative
    // joined wall meshes (including mitres and opening cuts). Rebuilding it
    // here from a bounds approximation used to overwrite that topology on
    // every load, which made connected walls look overlapped in plan and
    // removed meaningful interior edge loops in 3D. Local/legacy scenes that
    // lack a usable wall mesh still take the repair path below.
    if (_needsWallGeometryRepair(objects)) {
      _rebuildAllWallObjects(objects);
      _rebuildDetectedRooms(objects);
    }
    map['objects'] = objects;
    return _parseSceneMap(map, source: scene.source);
  }

  /// Rebuilds the lightweight plan-room graph from the current wall geometry.
  ///
  /// Native engine snapshots do not necessarily contain Room objects until a
  /// room mutation has been requested. Authoring tools still need a preview,
  /// so this intentionally creates temporary room objects without changing
  /// the document.
  static RenderScene detectRooms(RenderScene scene) {
    final map = _sceneMap(scene);
    final objects = _objectsFromSceneMap(map);
    if (objects.isEmpty) return scene;
    RenderSceneLevelBinding.normalizeObjects(objects, _levelsFromSceneMap(map));
    _rebuildDetectedRooms(objects);
    map['objects'] = objects;
    return _parseSceneMap(map, source: '${scene.source} ~ detected rooms');
  }

  static RenderScene updateRoom({
    required RenderScene scene,
    required int roomId,
    String? name,
    String? number,
  }) {
    final map = _sceneMap(scene);
    final objects = _objectsFromSceneMap(map);
    var modified = false;
    for (final object in objects) {
      final id = _toInt(object['element_id']) ?? _toInt(object['elementId']);
      final kind = (object['kind']?.toString() ?? '').toLowerCase();
      if (id == roomId && kind == 'room') {
        final metadata = Map<String, Object?>.from(
          object['metadata'] is Map ? object['metadata'] as Map : const {},
        );
        if (name != null) {
          metadata['name'] = name;
          metadata['room_name'] = name;
        }
        if (number != null) {
          metadata['room_number'] = number;
        }
        object['metadata'] = metadata;
        modified = true;
        break;
      }
    }
    if (!modified) return scene;
    map['objects'] = objects;
    return _parseSceneMap(map, source: '${scene.source} ~ update room $roomId');
  }

  static List<int> roomBoundaryWallIds(RenderSceneObject room) {
    final raw = room.metadata['boundary_wall_ids'];
    if (raw is List) {
      return raw.map(_toInt).whereType<int>().toSet().toList(growable: false);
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

  static bool _needsWallGeometryRepair(List<Map<String, Object?>> objects) {
    for (final object in objects) {
      final kind = (object['kind']?.toString() ?? '').toLowerCase();
      if (kind != 'wall') {
        continue;
      }
      final mesh = object['mesh'];
      if (mesh is! Map) {
        return true;
      }
      final positions = mesh['positions'];
      final indices = mesh['indices'];
      if (positions is! List ||
          positions.length < 4 ||
          indices is! List ||
          indices.length < 3) {
        return true;
      }
    }
    return false;
  }

  static RenderScene addDoor({
    required RenderScene scene,
    required RenderSceneObject hostWall,
    required double offsetMeters,
    double widthMeters = 0.9,
    double heightMeters = 2.1,
    int? levelId,
  }) {
    return _addOpening(
      scene: scene,
      hostWall: hostWall,
      offsetMeters: offsetMeters,
      widthMeters: widthMeters,
      heightMeters: heightMeters,
      sillHeightMeters: 0.0,
      levelId: levelId,
      kind: 'Door',
      materialCategory: 'generic',
    );
  }

  static RenderScene addWindow({
    required RenderScene scene,
    required RenderSceneObject hostWall,
    required double offsetMeters,
    double widthMeters = 1.2,
    double heightMeters = 1.2,
    double sillHeightMeters = 0.9,
    int? levelId,
  }) {
    return _addOpening(
      scene: scene,
      hostWall: hostWall,
      offsetMeters: offsetMeters,
      widthMeters: widthMeters,
      heightMeters: heightMeters,
      sillHeightMeters: sillHeightMeters,
      levelId: levelId,
      kind: 'Window',
      materialCategory: 'glass',
    );
  }

  static RenderScene addFloorForRoom({
    required RenderScene scene,
    required RenderSceneObject room,
    double thicknessMeters = 0.18,
    double topElevationMeters = 0.0,
    int? levelId,
  }) =>
      _addFloorForRoom(
        scene: scene,
        room: room,
        thicknessMeters: thicknessMeters,
        topElevationMeters: topElevationMeters,
        levelId: levelId,
      );

  static RenderScene addCeilingForRoom({
    required RenderScene scene,
    required RenderSceneObject room,
    double thicknessMeters = 0.05,
    double heightMeters = 3.0,
    int? levelId,
  }) =>
      _addCeilingForRoom(
        scene: scene,
        room: room,
        thicknessMeters: thicknessMeters,
        heightMeters: heightMeters,
        levelId: levelId,
      );

  static RenderScene addFloorFromBounds({
    required RenderScene scene,
    required RenderSceneBounds bounds,
    double thicknessMeters = 0.18,
    double topElevationMeters = 0.0,
    int? levelId,
  }) =>
      _addFloorFromBounds(
        scene: scene,
        bounds: bounds,
        thicknessMeters: thicknessMeters,
        topElevationMeters: topElevationMeters,
        levelId: levelId,
      );

  static RenderScene addCeilingFromBounds({
    required RenderScene scene,
    required RenderSceneBounds bounds,
    double thicknessMeters = 0.05,
    double heightMeters = 3.0,
    int? levelId,
  }) =>
      _addCeilingFromBounds(
        scene: scene,
        bounds: bounds,
        thicknessMeters: thicknessMeters,
        heightMeters: heightMeters,
        levelId: levelId,
      );

  static RenderScene addFloorFromWalls({
    required RenderScene scene,
    required List<RenderSceneObject> walls,
    double thicknessMeters = 0.18,
    double topElevationMeters = 0.0,
    int? levelId,
  }) =>
      _addFloorFromWalls(
        scene: scene,
        walls: walls,
        thicknessMeters: thicknessMeters,
        topElevationMeters: topElevationMeters,
        levelId: levelId,
      );

  static RenderScene addCeilingFromWalls({
    required RenderScene scene,
    required List<RenderSceneObject> walls,
    double thicknessMeters = 0.05,
    double heightMeters = 3.0,
    int? levelId,
  }) =>
      _addCeilingFromWalls(
        scene: scene,
        walls: walls,
        thicknessMeters: thicknessMeters,
        heightMeters: heightMeters,
        levelId: levelId,
      );

  static RenderScene addFloorFromPolygon({
    required RenderScene scene,
    required List<RenderScenePoint> polygon,
    double thicknessMeters = 0.18,
    double topElevationMeters = 0.0,
    int? levelId,
  }) =>
      _addFloorFromPolygon(
        scene: scene,
        polygon: polygon,
        thicknessMeters: thicknessMeters,
        topElevationMeters: topElevationMeters,
        levelId: levelId,
      );

  static RenderScene addCeilingFromPolygon({
    required RenderScene scene,
    required List<RenderScenePoint> polygon,
    double thicknessMeters = 0.05,
    double heightMeters = 3.0,
    int? levelId,
  }) =>
      _addCeilingFromPolygon(
        scene: scene,
        polygon: polygon,
        thicknessMeters: thicknessMeters,
        heightMeters: heightMeters,
        levelId: levelId,
      );

  static RenderScene addRoofFromPolygon({
    required RenderScene scene,
    required List<RenderScenePoint> polygon,
    double thicknessMeters = 0.18,
    double baseElevationMeters = 0.0,
    int? levelId,
    int roofType = 0,
    double? slopeDegrees,
    double overhangMeters = 0.0,
  }) =>
      _addRoofFromPolygon(
        scene: scene,
        polygon: polygon,
        thicknessMeters: thicknessMeters,
        baseElevationMeters: baseElevationMeters,
        levelId: levelId,
        roofType: roofType,
        slopeDegrees: slopeDegrees,
        overhangMeters: overhangMeters,
      );

  static RenderScene addRoofFromBounds({
    required RenderScene scene,
    required RenderSceneBounds bounds,
    double thicknessMeters = 0.18,
    double baseElevationMeters = 0.0,
    int? levelId,
    int roofType = 0,
    double? slopeDegrees,
    double overhangMeters = 0.0,
  }) =>
      _addRoofFromBounds(
        scene: scene,
        bounds: bounds,
        thicknessMeters: thicknessMeters,
        baseElevationMeters: baseElevationMeters,
        levelId: levelId,
        roofType: roofType,
        slopeDegrees: slopeDegrees,
        overhangMeters: overhangMeters,
      );

  static RenderScene updateSurfaceBoundary({
    required RenderScene scene,
    required RenderSceneObject object,
    required List<RenderScenePoint> polygon,
  }) =>
      _updateSurfaceBoundary(
        scene: scene,
        object: object,
        polygon: polygon,
      );
  static RenderScenePoint? projectModelPointToWallOffset(
    RenderSceneObject hostWall,
    RenderScenePoint point,
  ) {
    final geometry = _wallGeometry(hostWall);
    if (geometry == null) {
      return null;
    }

    final axis = geometry.end - geometry.start;
    final axisLength = geometry.length;
    if (axisLength <= 1e-9) {
      return null;
    }

    final toPoint = point - geometry.start;
    final t = _dot(toPoint, axis) / (axisLength * axisLength);
    final projected = geometry.start + axis.scale(t.clamp(0.0, 1.0));
    return projected;
  }

  static double? wallOffsetMeters(
      RenderSceneObject hostWall, RenderScenePoint point) {
    final geometry = _wallGeometry(hostWall);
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

      final geometry = _wallGeometry(object);
      if (geometry == null) {
        continue;
      }

      final double distance;
      if (geometry.isCurved && geometry.path.length >= 2) {
        var minSegDist = double.infinity;
        for (var i = 0; i + 1 < geometry.path.length; i++) {
          final projected = _projectPointToSegment(
            point,
            geometry.path[i],
            geometry.path[i + 1],
          );
          final d = point.distanceTo(projected);
          if (d < minSegDist) minSegDist = d;
        }
        distance = minSegDist;
      } else {
        final projected =
            _projectPointToSegment(point, geometry.start, geometry.end);
        distance = point.distanceTo(projected);
      }
      if (distance < bestDistance && distance <= toleranceMeters) {
        bestDistance = distance;
        bestWall = object;
      }
    }

    return bestWall;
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
      if (polygon != null && !_pointInPlanPolygon(point, polygon)) {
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

  static RenderScenePoint? openingCenterPoint({
    required RenderSceneObject hostWall,
    required double offsetMeters,
  }) {
    final geometry = _wallGeometry(hostWall);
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

  static RenderSceneObject? objectByStableId(RenderScene scene, String? id) =>
      RenderSceneQueries.objectByStableId(scene, id);

  static RenderSceneObject? objectById(RenderScene scene, int? id) =>
      RenderSceneQueries.objectById(scene, id);

  static RenderScenePoint? wallStartPoint(RenderSceneObject wall) =>
      RenderSceneQueries.wallStartPoint(wall);

  static RenderScenePoint? wallEndPoint(RenderSceneObject wall) =>
      RenderSceneQueries.wallEndPoint(wall);

  static List<RenderScenePoint> wallCenterlinePoints(RenderSceneObject wall) =>
      RenderSceneQueries.wallCenterlinePoints(wall);

  static RenderScenePoint? wallMidpointPoint(RenderSceneObject wall) =>
      RenderSceneQueries.wallMidpointPoint(wall);

  static WallArcGeometry? wallArcGeometry(RenderSceneObject wall) =>
      RenderSceneQueries.wallArcGeometry(wall);

  static double? wallThickness(RenderSceneObject wall) =>
      RenderSceneQueries.wallThickness(wall);

  static double? wallLength(RenderSceneObject wall) =>
      RenderSceneQueries.wallLength(wall);

  static int? wallLevelId(RenderSceneObject wall) =>
      RenderSceneQueries.wallLevelId(wall);

  static RenderScenePoint? wallAxisDirection(RenderSceneObject wall) =>
      RenderSceneQueries.wallAxisDirection(wall);

  static RenderScenePoint? wallPerpendicularDirection(RenderSceneObject wall) =>
      RenderSceneQueries.wallPerpendicularDirection(wall);

  static RenderScenePoint? wallCenterPoint(RenderSceneObject wall) =>
      RenderSceneQueries.wallCenterPoint(wall);

  static RenderSceneBounds sceneBoundsForObjects(
          List<RenderSceneObject> objects) =>
      RenderSceneQueries.sceneBoundsForObjects(objects);

  static List<RenderScenePoint> wallSnapPoints(RenderScene scene) =>
      RenderSceneQueries.wallSnapPoints(scene);

  static RenderSceneBounds? surfaceBoundsForWalls(
          List<RenderSceneObject> walls) =>
      RenderSceneQueries.surfaceBoundsForWalls(walls);

  static List<RenderScenePoint>? surfacePolygonForWalls(
    List<RenderSceneObject> walls, {
    double toleranceMeters = 0.45,
  }) =>
      RenderSceneQueries.surfacePolygonForWalls(
        walls,
        toleranceMeters: toleranceMeters,
      );

  static RenderScene deleteObject({
    required RenderScene scene,
    required RenderSceneObject target,
  }) =>
      RenderSceneQueries.deleteObject(scene: scene, target: target);

  static RenderScene ensureDefaultGround(
    RenderScene scene, {
    bool userDeletedGround = false,
  }) =>
      RenderSceneGroundHelper.ensureDefaultGround(
        scene,
        userDeletedGround: userDeletedGround,
      );

  static RenderScene updateGroundElevation(
    RenderScene scene,
    double newElevation,
  ) =>
      RenderSceneGroundHelper.updateGroundElevation(scene, newElevation);

  static RenderScene setWallAxis({
    required RenderScene scene,
    required RenderSceneObject wall,
    required RenderScenePoint start,
    required RenderScenePoint end,
  }) =>
      RenderSceneQueries.setWallAxis(
        scene: scene,
        wall: wall,
        start: start,
        end: end,
      );

  static RenderScene setCurvedWallGeometry({
    required RenderScene scene,
    required RenderSceneObject wall,
    required WallArcGeometry geometry,
  }) =>
      RenderSceneQueries.setCurvedWallGeometry(
        scene: scene,
        wall: wall,
        geometry: geometry,
      );

  static Map<int, ({RenderScenePoint start, RenderScenePoint end})>
      wallAxisUpdatesForJoin({
    required RenderScene scene,
    required RenderSceneObject wall,
    required RenderScenePoint start,
    required RenderScenePoint end,
    double toleranceMeters = 0.15,
  }) =>
          RenderSceneQueries.wallAxisUpdatesForJoin(
            scene: scene,
            wall: wall,
            start: start,
            end: end,
            toleranceMeters: toleranceMeters,
          );

  static RenderScene moveOpening({
    required RenderScene scene,
    required RenderSceneObject opening,
    required double offsetMeters,
  }) =>
      RenderSceneQueries.moveOpening(
        scene: scene,
        opening: opening,
        offsetMeters: offsetMeters,
      );

  static RenderScene synchronizeAutoRoomSurfaces({
    required RenderScene scene,
    bool includeFloors = true,
    bool includeCeilings = true,
    double floorThicknessMeters = 0.18,
    double floorTopElevationMeters = 0.0,
    double ceilingThicknessMeters = 0.05,
    double ceilingHeightMeters = 3.0,
  }) =>
      RenderSceneQueries.synchronizeAutoRoomSurfaces(
        scene: scene,
        includeFloors: includeFloors,
        includeCeilings: includeCeilings,
        floorThicknessMeters: floorThicknessMeters,
        floorTopElevationMeters: floorTopElevationMeters,
        ceilingThicknessMeters: ceilingThicknessMeters,
        ceilingHeightMeters: ceilingHeightMeters,
      );
}
