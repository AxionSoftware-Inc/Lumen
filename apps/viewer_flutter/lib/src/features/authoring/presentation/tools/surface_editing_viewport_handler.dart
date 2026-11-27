import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/application/engine/viewer_project_session.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../../viewer/presentation/workspace/workspace_session_state.dart';
import '../../application/authoring_command_service.dart';
import '../../application/geometry/wall_authoring_geometry.dart';
import '../authoring_workspace_bridge.dart';
import '../viewer_draft_session_controller.dart';
import 'opening_authoring_viewport_handler.dart';
import 'opening_tool_controller.dart';
import 'surface_boundary_edit_handler.dart';
import 'surface_draft_segment_handler.dart';
import 'surface_tool_controller.dart';
import 'viewport_snap_resolver.dart';
import 'wall_join_repair_controller.dart';
import 'wall_tool_controller.dart';

/// Handles surface boundary drafting/editing, snapping, wall join repair, and
/// opening commit workflows.
class SurfaceEditingViewportHandler {
  SurfaceEditingViewportHandler({
    required this.bridge,
    required this.hub,
  });

  final AuthoringWorkspaceBridge bridge;
  final AuthoringCoordinatorHub hub;

  ViewerWorkspaceUiController get uiController => bridge.uiController;
  WorkspaceSessionState get sessionState => bridge.sessionState;
  ViewerDraftSessionController get draftSession => bridge.draftSession;
  WallToolController get wallTool => bridge.wallTool;
  OpeningToolController get openingTool => bridge.openingTool;
  SurfaceToolController get surfaceTool => bridge.surfaceTool;
  RenderSceneViewportController get viewportController =>
      bridge.viewportController;
  AuthoringCommandService get authoringCommands => bridge.authoringCommands;
  bool Function() get isMounted => bridge.isMounted;
  bool getSnapDraftToGrid() => bridge.snapDraftToGrid;
  double getGridStepMeters() => bridge.gridStepMeters;
  bool isEngineBacked() => bridge.isEngineBacked;
  ViewerEngineSession? getEngineRepository() => bridge.engineRepository;
  WallSnapIndex? getWallSnapIndex() => bridge.wallSnapIndex;
  RenderScene? getWallSnapIndexScene() => bridge.wallSnapIndexScene;
  int? getWallSnapIndexLevelId() => bridge.wallSnapIndexLevelId;
  int? getWallSnapIndexExcludeWallId() => bridge.wallSnapIndexExcludeWallId;
  void setWallSnapIndexCache(
    WallSnapIndex? index,
    RenderScene? scene,
    int? levelId,
    int? excludeWallId,
  ) =>
      bridge.setWallSnapIndexCache(index, scene, levelId, excludeWallId);
  String surfaceKindKey() => hub.wallEditing.surfaceKindKey();
  String surfaceKindLabel() => hub.wallEditing.surfaceKindLabel();
  int surfaceTargetKind() => hub.wallEditing.surfaceTargetKind();
  bool draftCanConfirm() => hub.draftConfirm.canConfirm;
  RenderSceneObject? findWallNearPlanPoint(
    RenderScene scene,
    RenderScenePoint point, {
    double toleranceMeters = 0.45,
  }) =>
      bridge.findWallNearPlanPoint(
        scene,
        point,
        toleranceMeters: toleranceMeters,
      );
  RenderSceneObject? selectedObject(RenderScene? scene) =>
      hub.state.selectedObject(scene);
  Future<void> applyEngineSceneResult(
    RenderSceneLoadResult result, {
    required String message,
    int? revealElementId,
    int? selectElementId,
  }) =>
      hub.state.applyEngineSceneResult(
        result,
        message: message,
        revealElementId: revealElementId,
        selectElementId: selectElementId,
      );
  Future<void> applySceneChange(
    RenderScene scene, {
    required String message,
    bool authoritative = true,
    int? revealElementId,
    int? selectElementId,
  }) =>
      hub.state.applySceneChange(
        scene,
        message: message,
        authoritative: authoritative,
        revealElementId: revealElementId,
        selectElementId: selectElementId,
      );
  Future<void> clearDraft() => hub.state.clearDraft();
  Future<void> setInteractionMode(RenderSceneInteractionMode mode) =>
      hub.state.setInteractionMode(mode);
  Future<void> setProjectionMode(RenderSceneProjectionMode mode) =>
      bridge.setProjectionMode(mode);
  Future<void> selectLevel(RenderSceneLevel level) =>
      hub.state.selectLevel(level);
  void toggleBoundaryClosed() => hub.state.toggleBoundaryClosed();
  Future<void> confirmDraft() => hub.draftConfirm.confirmDraft();
  void Function(VoidCallback fn) get notifyState => bridge.notifyState;

  late final ViewportSnapResolver _snapResolver = ViewportSnapResolver(
    sessionState: sessionState,
    draftSession: draftSession,
    wallTool: wallTool,
    getSnapDraftToGrid: getSnapDraftToGrid,
    getGridStepMeters: getGridStepMeters,
    getWallSnapIndex: getWallSnapIndex,
    getWallSnapIndexScene: getWallSnapIndexScene,
    getWallSnapIndexLevelId: getWallSnapIndexLevelId,
    getWallSnapIndexExcludeWallId: getWallSnapIndexExcludeWallId,
    setWallSnapIndexCache: setWallSnapIndexCache,
  );

  late final SurfaceDraftSegmentHandler _draftSegments =
      SurfaceDraftSegmentHandler(
    uiController: uiController,
    draftSession: draftSession,
    surfaceTool: surfaceTool,
    viewportController: viewportController,
    surfaceKindKey: surfaceKindKey,
    surfaceBoundarySnap: surfaceBoundarySnap,
    draftCanConfirm: draftCanConfirm,
    toggleBoundaryClosed: toggleBoundaryClosed,
    confirmDraft: confirmDraft,
    notifyState: notifyState,
  );

  late final WallJoinRepairController _wallJoinRepair =
      WallJoinRepairController(
    uiController: uiController,
    sessionState: sessionState,
    surfaceTool: surfaceTool,
    authoringCommands: authoringCommands,
    isMounted: isMounted,
    isEngineBacked: isEngineBacked,
    getEngineRepository: getEngineRepository,
    draftCanConfirm: draftCanConfirm,
    applyEngineSceneResult: applyEngineSceneResult,
    syncSurfaceDraftFromWalls: syncSurfaceDraftFromWalls,
    notifyState: notifyState,
  );

  late final OpeningAuthoringViewportHandler _openingAuthoring =
      OpeningAuthoringViewportHandler(
    uiController: uiController,
    sessionState: sessionState,
    draftSession: draftSession,
    openingTool: openingTool,
    viewportController: viewportController,
    authoringCommands: authoringCommands,
    isMounted: isMounted,
    isEngineBacked: isEngineBacked,
    getEngineRepository: getEngineRepository,
    selectedObject: selectedObject,
    applyEngineSceneResult: applyEngineSceneResult,
    applySceneChange: applySceneChange,
    clearDraft: clearDraft,
    setInteractionMode: setInteractionMode,
    setProjectionMode: setProjectionMode,
    selectLevel: selectLevel,
    notifyState: notifyState,
  );

  late final SurfaceBoundaryEditHandler _boundaryEditor =
      SurfaceBoundaryEditHandler(
    uiController: uiController,
    sessionState: sessionState,
    draftSession: draftSession,
    surfaceTool: surfaceTool,
    viewportController: viewportController,
    authoringCommands: authoringCommands,
    isMounted: isMounted,
    isEngineBacked: isEngineBacked,
    getEngineRepository: getEngineRepository,
    surfaceKindLabel: surfaceKindLabel,
    surfaceTargetKind: surfaceTargetKind,
    surfaceBoundarySnap: surfaceBoundarySnap,
    syncSurfaceDraftPreview: syncSurfaceDraftPreview,
    applyEngineSceneResult: applyEngineSceneResult,
    applySceneChange: applySceneChange,
    clearDraft: clearDraft,
    setInteractionMode: setInteractionMode,
    setProjectionMode: setProjectionMode,
    selectLevel: selectLevel,
    notifyState: notifyState,
  );

  double levelElevationForActiveSurface(RenderScene scene) {
    return scene.levelById(sessionState.activeLevelId)?.elevationMeters ??
        (sessionState.activeLevelId == null ? 0.0 : surfaceTool.floorTopMeters);
  }

  Future<void> repairWallJoins() => _wallJoinRepair.repairWallJoins();

  void syncSurfaceDraftPreview() => _draftSegments.syncSurfaceDraftPreview();

  RenderScenePoint surfaceBoundarySnap(RenderScenePoint rawPoint) =>
      _snapResolver.surfaceBoundarySnap(rawPoint);

  void beginSurfaceBoundarySegment(RenderScenePoint? rawPoint) =>
      _draftSegments.beginSurfaceBoundarySegment(rawPoint);

  void updateSurfaceBoundarySegment(
    RenderScenePoint? rawPoint, {
    bool announce = true,
  }) =>
      _draftSegments.updateSurfaceBoundarySegment(rawPoint, announce: announce);

  Future<void> commitSurfaceBoundarySegment(RenderScenePoint? rawPoint) =>
      _draftSegments.commitSurfaceBoundarySegment(rawPoint);

  List<RenderScenePoint> surfaceProfilePointsForCommit() =>
      _draftSegments.surfaceProfilePointsForCommit();

  RenderSceneObject? resolveHostWall(
    RenderScene scene,
    RenderSceneObject? tappedObject,
  ) =>
      _openingAuthoring.resolveHostWall(scene, tappedObject);

  RenderScenePoint snapPoint(RenderScenePoint point, [double? step]) =>
      _snapResolver.snapPoint(point, step);

  WallSnapIndex? wallSnapIndexFor({int? excludeWallId}) =>
      _snapResolver.wallSnapIndexFor(excludeWallId: excludeWallId);

  RenderScenePoint draftLinePoint({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
    bool useOrthogonalSnap = true,
    int? excludeWallId,
  }) =>
      _snapResolver.draftLinePoint(
        rawPoint: rawPoint,
        referenceStart: referenceStart,
        useOrthogonalSnap: useOrthogonalSnap,
        excludeWallId: excludeWallId,
      );

  RenderScenePoint wallDraftPoint({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
  }) =>
      _snapResolver.wallDraftPoint(
        rawPoint: rawPoint,
        referenceStart: referenceStart,
      );

  double snapDouble(double value, double step) =>
      _snapResolver.snapDouble(value, step);

  Future<void> commitOpeningDraft(
    RenderScene scene,
    RenderSceneObject hostWall,
  ) =>
      _openingAuthoring.commitOpeningDraft(scene, hostWall);

  void syncOpeningDraft() => _openingAuthoring.syncOpeningDraft();

  void syncSurfaceDraftFromWalls(RenderScene scene) =>
      _draftSegments.syncSurfaceDraftFromWalls(scene);

  List<RenderScenePoint>? roomPolygonForPickedWalls(
    RenderScene scene,
    Set<int> selectedWallIds,
  ) =>
      _draftSegments.roomPolygonForPickedWalls(scene, selectedWallIds);

  Future<void> startEditingSurfaceBoundary(RenderSceneObject object) =>
      _boundaryEditor.startEditingSurfaceBoundary(object);

  Future<void> startWallOpeningAuthoring(RenderSceneObject hostWall) =>
      _openingAuthoring.startWallOpeningAuthoring(hostWall);

  void handleBoundaryEditDragStart(RenderScenePoint point) =>
      _boundaryEditor.handleBoundaryEditDragStart(point);

  void handleBoundaryEditDragUpdate(RenderScenePoint point) =>
      _boundaryEditor.handleBoundaryEditDragUpdate(point);

  void handleBoundaryEditDragEnd() =>
      _boundaryEditor.handleBoundaryEditDragEnd();

  Future<void> commitEditingSurfaceBoundary() =>
      _boundaryEditor.commitEditingSurfaceBoundary();
}
