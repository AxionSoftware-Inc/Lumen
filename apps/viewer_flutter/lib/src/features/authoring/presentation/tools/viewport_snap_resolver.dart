import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../../viewer/presentation/workspace/workspace_session_state.dart';
import '../../application/geometry/wall_authoring_geometry.dart';
import '../viewer_draft_session_controller.dart';
import 'wall_tool_controller.dart';

/// Resolves wall, grid, and boundary snapping points for authoring tools.
class ViewportSnapResolver {
  const ViewportSnapResolver({
    required this.sessionState,
    required this.draftSession,
    required this.wallTool,
    required this.getSnapDraftToGrid,
    required this.getGridStepMeters,
    required this.getWallSnapIndex,
    required this.getWallSnapIndexScene,
    required this.getWallSnapIndexLevelId,
    required this.getWallSnapIndexExcludeWallId,
    required this.setWallSnapIndexCache,
  });

  final WorkspaceSessionState sessionState;
  final ViewerDraftSessionController draftSession;
  final WallToolController wallTool;
  final bool Function() getSnapDraftToGrid;
  final double Function() getGridStepMeters;
  final WallSnapIndex? Function() getWallSnapIndex;
  final RenderScene? Function() getWallSnapIndexScene;
  final int? Function() getWallSnapIndexLevelId;
  final int? Function() getWallSnapIndexExcludeWallId;
  final void Function(
    WallSnapIndex? index,
    RenderScene? scene,
    int? levelId,
    int? excludeWallId,
  ) setWallSnapIndexCache;

  RenderScenePoint surfaceBoundarySnap(RenderScenePoint rawPoint) {
    final wallSnap = wallSnapIndexFor();
    if (wallSnap != null) {
      final wallPoint = WallAuthoringGeometry.snapBoundaryPointToWalls(
        rawPoint,
        snapIndex: wallSnap,
      );
      if (wallPoint != null) return wallPoint;
    }
    return getSnapDraftToGrid() ? snapPoint(rawPoint) : rawPoint;
  }

  RenderScenePoint snapPoint(RenderScenePoint point, [double? step]) {
    return WallAuthoringGeometry.snapPoint(
      point,
      enabled: getSnapDraftToGrid(),
      stepMeters: step ?? getGridStepMeters(),
    );
  }

  WallSnapIndex? wallSnapIndexFor({int? excludeWallId}) {
    final scene = sessionState.scene;
    if (scene == null) return null;
    var levelId = sessionState.activeLevelId;
    if (excludeWallId != null) {
      for (final object in scene.objects) {
        if (object.kindKey == 'wall' && object.elementId == excludeWallId) {
          levelId = object.levelId ?? levelId;
          break;
        }
      }
    }
    if (getWallSnapIndexScene() == scene &&
        getWallSnapIndexLevelId() == levelId &&
        getWallSnapIndexExcludeWallId() == excludeWallId) {
      return getWallSnapIndex();
    }
    final nextIndex = WallSnapIndex.fromScene(
      scene,
      levelId: levelId,
      excludeWallId: excludeWallId,
    );
    setWallSnapIndexCache(nextIndex, scene, levelId, excludeWallId);
    return nextIndex;
  }

  RenderScenePoint draftLinePoint({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
    bool useOrthogonalSnap = true,
    int? excludeWallId,
  }) {
    final tolerance =
        (sessionState.settings.snapTolerancePixels / 40.0).clamp(0.1, 1.0);
    return WallAuthoringGeometry.resolveLineEndpoint(
      rawPoint: rawPoint,
      referenceStart: referenceStart,
      scene: sessionState.scene,
      activeLevelId: sessionState.activeLevelId,
      snapToGrid: getSnapDraftToGrid(),
      gridStepMeters: getGridStepMeters(),
      snapToleranceMeters: tolerance,
      endpointSnap: sessionState.settings.snappingEnabled &&
          sessionState.settings.endpointSnap,
      midpointSnap: sessionState.settings.snappingEnabled &&
          sessionState.settings.midpointSnap,
      projectionMode: sessionState.projectionMode,
      useOrthogonalSnap:
          useOrthogonalSnap && sessionState.settings.snappingEnabled,
      wallOrthogonalSnap:
          draftSession.interactionMode == RenderSceneInteractionMode.addWall ||
              draftSession.interactionMode ==
                  RenderSceneInteractionMode.moveWall,
      excludeWallId: excludeWallId,
      snapIndex:
          (draftSession.interactionMode == RenderSceneInteractionMode.addWall ||
                  draftSession.interactionMode ==
                      RenderSceneInteractionMode.moveWall)
              ? wallSnapIndexFor(excludeWallId: excludeWallId)
              : null,
    );
  }

  /// Resolves a wall-tool point according to the active construction mode.
  RenderScenePoint wallDraftPoint({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
  }) {
    if (wallTool.drawMode == WallDrawMode.rectangle ||
        wallTool.drawMode == WallDrawMode.arc) {
      return WallAuthoringGeometry.snapPoint(
        rawPoint,
        enabled: getSnapDraftToGrid(),
        stepMeters: WallAuthoringGeometry.wallGridStepMeters,
      );
    }
    return draftLinePoint(
      rawPoint: rawPoint,
      referenceStart: referenceStart,
    );
  }

  double snapDouble(double value, double step) {
    return WallAuthoringGeometry.snapDouble(
      value,
      enabled: getSnapDraftToGrid(),
      step: step,
    );
  }
}
