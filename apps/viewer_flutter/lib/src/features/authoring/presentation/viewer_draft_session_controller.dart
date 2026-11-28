import 'package:flutter/foundation.dart';

import '../../../core/application/render_scene/render_scene_models.dart';
import '../application/geometry/wall_authoring_geometry.dart';
import '../application/geometry/datum_guide_editor.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import 'tools/wall_tool_controller.dart';

/// Holds transient viewport drafting and move-gesture state for the active
/// authoring tool.
class ViewerDraftSessionController extends ChangeNotifier {
  RenderSceneInteractionMode interactionMode =
      RenderSceneInteractionMode.select;
  RenderScenePoint? draftWallStart;
  RenderScenePoint? draftWallEnd;
  RenderScenePoint? draftSectionStart;
  RenderScenePoint? draftSectionEnd;
  RenderScenePoint? draftCameraEye;
  RenderScenePoint? draftCameraTarget;
  double draftCameraEyeOffsetMeters = 1.65;
  double draftCameraTargetOffsetMeters = 1.65;
  double draftCameraFovDegrees = 45.0;
  RenderSceneObject? draftMoveTarget;
  RenderSceneObject? draftRoom;
  RenderScenePoint? draftRoomPoint;
  bool draftRoomValid = false;
  RenderScenePoint? moveAnchorPoint;
  RenderScenePoint? moveWallOriginalStart;
  RenderScenePoint? moveWallOriginalEnd;
  WallArcGeometry? draftWallArcGeometry;
  RenderScenePoint? draftMoveElementPoint;
  int? draftMoveLevelId;
  double? moveLevelOriginalElevation;
  DatumGuide? draftDatumGuide;
  DatumGuideHandle? draftDatumHandle;
  RenderScenePoint? draftDatumStart;
  RenderScenePoint? draftDatumEnd;
  WallMoveMode wallMoveMode = WallMoveMode.translate;
  RenderSceneObject? editingSurfaceTarget;
  int? draggingSurfaceVertexIndex;
  RenderSceneObject? draftStairEditTarget;
  int? draftStairVertexIndex;
  List<RenderScenePoint>? draftStairPathPoints;
  bool surfaceBoundaryMultiTouch = false;
  bool openingGestureActive = false;
  double? wallOpeningDragStartOffset;

  void resetTransientDrafts() {
    draftWallStart = null;
    draftWallEnd = null;
    draftSectionStart = null;
    draftSectionEnd = null;
    draftCameraEye = null;
    draftCameraTarget = null;
    draftMoveTarget = null;
    draftRoom = null;
    draftRoomPoint = null;
    draftRoomValid = false;
    moveAnchorPoint = null;
    moveWallOriginalStart = null;
    moveWallOriginalEnd = null;
    draftWallArcGeometry = null;
    draftMoveElementPoint = null;
    draftMoveLevelId = null;
    moveLevelOriginalElevation = null;
    draftDatumGuide = null;
    draftDatumHandle = null;
    draftDatumStart = null;
    draftDatumEnd = null;
    editingSurfaceTarget = null;
    draggingSurfaceVertexIndex = null;
    draftStairEditTarget = null;
    draftStairVertexIndex = null;
    draftStairPathPoints = null;
    surfaceBoundaryMultiTouch = false;
    openingGestureActive = false;
    wallOpeningDragStartOffset = null;
  }

  void notify() => notifyListeners();
}
