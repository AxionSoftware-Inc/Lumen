import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/application/render_scene/render_scene_room_analysis.dart';
import '../../../../core/application/render_scene/render_scene_wall_metrics.dart';
import '../../../../core/domain/elements/bim_element_kind_catalog.dart';
import '../geometry/wall_authoring_geometry.dart';
import 'render_scene_ground_helper.dart';
import 'render_scene_level_binding.dart';
import 'render_scene_queries.dart';

export 'render_scene_ground_helper.dart';
export 'render_scene_level_binding.dart';
export 'render_scene_queries.dart';

/// Thin compatibility facade for production scene queries and lightweight
/// metadata helpers.
///
/// The C++ engine (`src/core`) + gateway contracts own all BIM mesh synthesis
/// and geometry authoring. Legacy Dart fallback geometry builders live in
/// `test/support/legacy_render_scene_editor.dart` for fixture construction.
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

  static RenderSceneLevel? levelById(RenderScene scene, int? levelId) =>
      scene.levelById(levelId);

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

  static RenderScene normalizeSceneGeometry(RenderScene scene) {
    if (scene.objects.isEmpty) {
      return scene;
    }
    final raw = scene.toJson();
    final objects = (raw['objects'] as List<dynamic>? ?? const <dynamic>[])
        .whereType<Map>()
        .map((entry) => Map<String, Object?>.from(entry.cast<String, Object?>()))
        .toList(growable: true);
    if (objects.isEmpty) {
      return scene;
    }
    final levels = (raw['levels'] as List<dynamic>? ?? const <dynamic>[])
        .whereType<Map>()
        .map((entry) => Map<String, Object?>.from(entry.cast<String, Object?>()))
        .toList(growable: false);
    RenderSceneLevelBinding.normalizeObjects(objects, levels);
    raw['objects'] = objects;
    return parseRenderSceneMap(raw, source: scene.source).scene ?? scene;
  }

  static RenderScene detectRooms(RenderScene scene) =>
      RenderSceneRoomDetector.detectRooms(scene);

  static RenderScene updateRoom({
    required RenderScene scene,
    required int roomId,
    String? name,
    String? number,
  }) {
    var modified = false;
    final nextObjects = scene.objects.map((object) {
      if (object.elementId != roomId || object.kindKey != 'room') {
        return object;
      }
      final metadata = Map<String, Object?>.from(object.metadata);
      if (name != null) {
        metadata['name'] = name;
        metadata['room_name'] = name;
      }
      if (number != null) {
        metadata['room_number'] = number;
      }
      modified = true;
      return object.copyWith(metadata: metadata);
    }).toList(growable: false);
    if (!modified) return scene;
    return scene.copyWith(
      source: '${scene.source} ~ update room $roomId',
      objects: nextObjects,
    );
  }

  static bool isGlassWall(RenderScene scene, RenderSceneObject wall) =>
      RenderSceneQueries.isGlassWall(scene, wall);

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

  static List<int> roomBoundaryWallIds(RenderSceneObject room) =>
      RenderSceneQueries.roomBoundaryWallIds(room);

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
}
