import '../../../../core/application/render_scene/render_scene_models.dart';
import '../scene/render_scene_editor.dart';

final class RoomPlacementPreviewPlan {
  const RoomPlacementPreviewPlan({
    required this.room,
    required this.previewPoints,
    required this.valid,
    required this.areaSquareMeters,
  });

  final RenderSceneObject? room;
  final List<RenderScenePoint> previewPoints;
  final bool valid;
  final double? areaSquareMeters;
}

/// Pure room-preview policy used while the pointer moves inside a plan view.
///
/// Native persistence is deliberately excluded. This planner only derives the
/// candidate room, its boundary/invalid marker and semantic area from the
/// current immutable scene snapshot.
abstract final class RoomPlacementPreviewPlanner {
  static RoomPlacementPreviewPlan plan({
    required RenderScene scene,
    required RenderScenePoint point,
    required int? activeLevelId,
    RenderSceneObject? pickedObject,
  }) {
    final pickedRoom = pickedObject?.kindKey == 'room' ? pickedObject : null;
    final detected = pickedRoom == null ? RenderSceneEditor.detectRooms(scene) : scene;
    final room = pickedRoom ??
        RenderSceneEditor.roomContainingPoint(
          detected,
          point,
          levelId: activeLevelId,
        );
    final polygon = room == null
        ? null
        : RenderSceneEditor.roomBoundaryPolygon(detected, room);
    final valid = room != null &&
        polygon != null &&
        polygon.length >= 3 &&
        RenderSceneEditor.roomBoundaryWallIds(room).isNotEmpty;

    return RoomPlacementPreviewPlan(
      room: valid ? room : null,
      previewPoints: polygon != null && valid
          ? List<RenderScenePoint>.unmodifiable(polygon)
          : const <RenderScenePoint>[],
      valid: valid,
      areaSquareMeters: valid ? _areaSquareMeters(room) : null,
    );
  }

  static double? _areaSquareMeters(RenderSceneObject room) {
    final value = room.metadata['area_m2'];
    return value is num ? value.toDouble() : null;
  }
}
