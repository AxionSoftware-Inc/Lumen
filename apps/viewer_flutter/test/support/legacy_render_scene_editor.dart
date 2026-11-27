import 'dart:math' as math;

import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_room_analysis.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_wall_metrics.dart';
import 'package:viewer_flutter/src/core/domain/assemblies/wall_type_catalog.dart';
import 'package:viewer_flutter/src/core/domain/elements/bim_element_kind_catalog.dart';
import 'package:viewer_flutter/src/features/authoring/application/geometry/surface_authoring_geometry.dart';
import 'package:viewer_flutter/src/features/authoring/application/geometry/wall_authoring_geometry.dart';
import 'package:viewer_flutter/src/features/authoring/application/scene/render_scene_editor.dart'
    hide RenderSceneEditor;

export 'package:viewer_flutter/src/features/authoring/application/scene/render_scene_editor.dart'
    hide RenderSceneEditor;

part 'legacy_scene/render_scene_editor_scene_helpers.dart';
part 'legacy_scene/render_scene_editor_support.dart';
part 'legacy_scene/render_scene_editor_geometry.dart';
part 'legacy_scene/render_scene_editor_authoring_helpers.dart';
part 'legacy_scene/render_scene_editor_authoring_wall_profiles.dart';
part 'legacy_scene/render_scene_editor_authoring_openings.dart';
part 'legacy_scene/render_scene_editor_authoring_walls.dart';
part 'legacy_scene/render_scene_editor_authoring_levels.dart';
part 'legacy_scene/render_scene_editor_authoring_surfaces.dart';
part 'legacy_scene/render_scene_editor_modifications.dart';

void _rebuildDetectedRooms(List<Map<String, Object?>> objects) =>
    RenderSceneRoomDetector.rebuildDetectedRooms(objects);

/// Test-only legacy client-side fallback BIM scene editor used by fixture and
/// unit tests to synthesize 3D scenes purely in Dart.
class RenderSceneEditor {
  const RenderSceneEditor._();

  static const double defaultWallThicknessMeters =
      RenderSceneWallMetrics.defaultWallThicknessMeters;
  static const double defaultWallHeightMeters =
      RenderSceneWallMetrics.defaultWallHeightMeters;

  static List<RenderSceneLevel> levels(RenderScene scene) => scene.levels;

  static List<RenderSceneSection> sections(RenderScene scene) => scene.sections;

  static RenderScene addSection({
    required RenderScene scene,
    required RenderSceneSection section,
  }) {
    final nextSections = List<RenderSceneSection>.from(scene.sections);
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
    final nextSections = List<RenderSceneSection>.from(scene.sections)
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
  }) =>
      _addWallInternal(
        scene: scene,
        start: start,
        end: end,
        heightMeters: heightMeters,
        thicknessMeters: thicknessMeters,
        levelId: levelId,
        topLevelId: topLevelId,
      );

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
  }) =>
      _addCurvedWallInternal(
        scene: scene,
        start: start,
        end: end,
        center: center,
        radiusMeters: radiusMeters,
        startAngleRadians: startAngleRadians,
        sweepRadians: sweepRadians,
        heightMeters: heightMeters,
        thicknessMeters: thicknessMeters,
        levelId: levelId,
        topLevelId: topLevelId,
      );

  static RenderScene normalizeSceneGeometry(RenderScene scene) {
    final map = _sceneMap(scene);
    final objects = _objectsFromSceneMap(map);
    if (objects.isEmpty) {
      return scene;
    }
    RenderSceneLevelBinding.normalizeObjects(objects, _levelsFromSceneMap(map));
    if (_needsWallGeometryRepair(objects)) {
      _rebuildAllWallObjects(objects);
      _rebuildDetectedRooms(objects);
    }
    map['objects'] = objects;
    return _parseSceneMap(map, source: scene.source);
  }

  static RenderScene detectRooms(RenderScene scene) {
    final map = _sceneMap(scene);
    final objects = _objectsFromSceneMap(map);
    if (objects.isEmpty) return scene;
    RenderSceneLevelBinding.normalizeObjects(objects, _levelsFromSceneMap(map));
    RenderSceneRoomDetector.rebuildDetectedRooms(objects);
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

  static List<int> roomBoundaryWallIds(RenderSceneObject room) =>
      RenderSceneRoomDetector.roomBoundaryWallIds(room);

  static List<RenderScenePoint>? roomBoundaryPolygon(
    RenderScene scene,
    RenderSceneObject room, {
    double toleranceMeters = 0.45,
  }) =>
      RenderSceneQueries.roomBoundaryPolygon(
        scene,
        room,
        toleranceMeters: toleranceMeters,
      );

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
  }) =>
      _addOpening(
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

  static RenderScene addWindow({
    required RenderScene scene,
    required RenderSceneObject hostWall,
    required double offsetMeters,
    double widthMeters = 1.2,
    double heightMeters = 1.2,
    double sillHeightMeters = 0.9,
    int? levelId,
  }) =>
      _addOpening(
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

  static RenderScene addWallOpening({
    required RenderScene scene,
    required RenderSceneObject hostWall,
    required double offsetMeters,
    required double widthMeters,
    required double heightMeters,
    double sillHeightMeters = 0.0,
    int? levelId,
  }) =>
      _addOpening(
        scene: scene,
        hostWall: hostWall,
        offsetMeters: offsetMeters,
        widthMeters: widthMeters,
        heightMeters: heightMeters,
        sillHeightMeters: sillHeightMeters,
        levelId: levelId,
        kind: 'Opening',
        materialCategory: 'generic',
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
  ) =>
      RenderSceneQueries.projectModelPointToWallOffset(hostWall, point);

  static double? wallOffsetMeters(
    RenderSceneObject hostWall,
    RenderScenePoint point,
  ) =>
      RenderSceneQueries.wallOffsetMeters(hostWall, point);

  static RenderSceneObject? hostWallForOpening(
    RenderScene scene,
    RenderScenePoint point, {
    double toleranceMeters = 0.35,
  }) =>
      RenderSceneQueries.hostWallForOpening(
        scene,
        point,
        toleranceMeters: toleranceMeters,
      );

  static RenderSceneObject? roomContainingPoint(
    RenderScene scene,
    RenderScenePoint point, {
    int? levelId,
  }) =>
      RenderSceneQueries.roomContainingPoint(scene, point, levelId: levelId);

  static RenderScenePoint? openingCenterPoint({
    required RenderSceneObject hostWall,
    required double offsetMeters,
  }) =>
      RenderSceneQueries.openingCenterPoint(
        hostWall: hostWall,
        offsetMeters: offsetMeters,
      );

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

  static double? wallHeight(RenderSceneObject wall) =>
      RenderSceneQueries.wallHeight(wall);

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
      RenderSceneModifications.deleteObject(scene: scene, target: target);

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
      RenderSceneModifications.setWallAxis(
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
      RenderSceneModifications.setCurvedWallGeometry(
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
          RenderSceneModifications.wallAxisUpdatesForJoin(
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
      RenderSceneModifications.moveOpening(
        scene: scene,
        opening: opening,
        offsetMeters: offsetMeters,
      );
}
