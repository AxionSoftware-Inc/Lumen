import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/application/engine/viewer_project_session.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../../viewer/presentation/workspace/workspace_session_state.dart';
import '../../application/authoring_command_service.dart';
import '../../application/geometry/wall_authoring_geometry.dart';
import '../authoring_workspace_bridge.dart';
import '../viewer_draft_session_controller.dart';
import 'opening_and_trim_viewport_handler.dart';
import 'opening_tool_controller.dart';
import 'surface_tap_viewport_handler.dart';
import 'surface_tool_controller.dart';
import 'trim_extend_tool_controller.dart';
import 'wall_move_preview_handler.dart';

/// Handles wall, opening, level move, trim/extend, and surface tap viewport
/// editing gestures.
class WallEditingViewportHandler {
  WallEditingViewportHandler({
    required this.bridge,
    required this.hub,
  });

  final AuthoringWorkspaceBridge bridge;
  final AuthoringCoordinatorHub hub;

  ViewerWorkspaceUiController get uiController => bridge.uiController;
  WorkspaceSessionState get sessionState => bridge.sessionState;
  ViewerDraftSessionController get draftSession => bridge.draftSession;
  OpeningToolController get openingTool => bridge.openingTool;
  SurfaceToolController get surfaceTool => bridge.surfaceTool;
  TrimExtendToolController get trimTool => bridge.trimTool;
  RenderSceneViewportController get viewportController =>
      bridge.viewportController;
  AuthoringCommandService get authoringCommands => bridge.authoringCommands;
  bool Function() get isMounted => bridge.isMounted;
  bool getSnapDraftToGrid() => bridge.snapDraftToGrid;
  bool isEngineBacked() => bridge.isEngineBacked;
  ViewerEngineSession? getEngineRepository() => bridge.engineRepository;
  bool draftCanConfirm() => hub.draftConfirm.canConfirm;
  (RenderScenePoint, RenderScenePoint) levelDraftEndpointsForElevation(
    RenderScene scene,
    double elevationMeters,
  ) =>
      hub.moveStart.levelDraftEndpointsForElevation(scene, elevationMeters);
  Future<void> selectObject(RenderSceneObject object) =>
      hub.state.selectObject(object);
  void primeOpeningDraftFromObject(RenderSceneObject object) =>
      hub.state.primeOpeningDraftFromObject(object);
  double snapDouble(double value, [double step = 0.05]) =>
      hub.surfaceEditing.snapDouble(value, step);
  WallSnapIndex? wallSnapIndexFor({int? excludeWallId}) =>
      hub.surfaceEditing.wallSnapIndexFor(excludeWallId: excludeWallId);
  RenderScenePoint snapPoint(RenderScenePoint point) =>
      hub.surfaceEditing.snapPoint(point);
  RenderSceneObject? selectedObject(RenderScene? scene) =>
      hub.state.selectedObject(scene);
  RenderScenePoint draftLinePoint({
    int? excludeWallId,
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
    bool useOrthogonalSnap = true,
  }) =>
      hub.surfaceEditing.draftLinePoint(
        excludeWallId: excludeWallId,
        rawPoint: rawPoint,
        referenceStart: referenceStart,
        useOrthogonalSnap: useOrthogonalSnap,
      );
  void syncOpeningDraft() => hub.surfaceEditing.syncOpeningDraft();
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
  RenderSceneObject? resolvePlanPick(
    RenderScenePoint point,
    Set<String> kinds,
    double tolerance,
  ) =>
      bridge.resolvePlanPick(point, kinds, tolerance);
  void beginSurfaceBoundarySegment(RenderScenePoint start) =>
      hub.surfaceEditing.beginSurfaceBoundarySegment(start);
  Future<void> commitSurfaceBoundarySegment(RenderScenePoint? point) =>
      hub.surfaceEditing.commitSurfaceBoundarySegment(point);
  Future<void> confirmDraft() => hub.draftConfirm.confirmDraft();
  void syncSurfaceDraftFromWalls(RenderScene scene) =>
      hub.surfaceEditing.syncSurfaceDraftFromWalls(scene);
  void syncSurfaceDraftPreview() => hub.surfaceEditing.syncSurfaceDraftPreview();
  void handleBoundaryEditDragStart(RenderScenePoint rawPoint) =>
      hub.surfaceEditing.handleBoundaryEditDragStart(rawPoint);
  void handleBoundaryEditDragEnd() =>
      hub.surfaceEditing.handleBoundaryEditDragEnd();
  void Function(VoidCallback fn) get notifyState => bridge.notifyState;

  late final WallMovePreviewHandler _wallMoveHandler = WallMovePreviewHandler(
    draftSession: draftSession,
    viewportController: viewportController,
    authoringCommands: authoringCommands,
    wallSnapIndexFor: wallSnapIndexFor,
    draftLinePoint: draftLinePoint,
  );

  late final OpeningAndTrimViewportHandler _openingAndTrimHandler =
      OpeningAndTrimViewportHandler(
    uiController: uiController,
    sessionState: sessionState,
    draftSession: draftSession,
    openingTool: openingTool,
    trimTool: trimTool,
    viewportController: viewportController,
    authoringCommands: authoringCommands,
    isMounted: isMounted,
    getSnapDraftToGrid: getSnapDraftToGrid,
    isEngineBacked: isEngineBacked,
    getEngineRepository: getEngineRepository,
    draftCanConfirm: draftCanConfirm,
    levelDraftEndpointsForElevation: levelDraftEndpointsForElevation,
    selectObject: selectObject,
    primeOpeningDraftFromObject: primeOpeningDraftFromObject,
    snapDouble: snapDouble,
    selectedObject: selectedObject,
    syncOpeningDraft: syncOpeningDraft,
    applyEngineSceneResult: applyEngineSceneResult,
    clearDraft: clearDraft,
    confirmDraft: confirmDraft,
    notifyState: notifyState,
  );

  late final SurfaceTapViewportHandler _surfaceTapHandler =
      SurfaceTapViewportHandler(
    uiController: uiController,
    sessionState: sessionState,
    draftSession: draftSession,
    surfaceTool: surfaceTool,
    viewportController: viewportController,
    authoringCommands: authoringCommands,
    isMounted: isMounted,
    getSnapDraftToGrid: getSnapDraftToGrid,
    isEngineBacked: isEngineBacked,
    getEngineRepository: getEngineRepository,
    selectObject: selectObject,
    snapPoint: snapPoint,
    findWallNearPlanPoint: findWallNearPlanPoint,
    applyEngineSceneResult: applyEngineSceneResult,
    applySceneChange: applySceneChange,
    clearDraft: clearDraft,
    resolvePlanPick: resolvePlanPick,
    beginSurfaceBoundarySegment: beginSurfaceBoundarySegment,
    commitSurfaceBoundarySegment: commitSurfaceBoundarySegment,
    confirmDraft: confirmDraft,
    syncSurfaceDraftFromWalls: syncSurfaceDraftFromWalls,
    syncSurfaceDraftPreview: syncSurfaceDraftPreview,
    handleBoundaryEditDragStart: handleBoundaryEditDragStart,
    handleBoundaryEditDragEnd: handleBoundaryEditDragEnd,
    notifyState: notifyState,
  );

  void updateMoveLevelPreview({
    required RenderScene scene,
    required RenderScenePoint point,
  }) =>
      _openingAndTrimHandler.updateMoveLevelPreview(scene: scene, point: point);

  Future<void> handleMoveOpeningTap(
    RenderScene scene,
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) =>
      _openingAndTrimHandler.handleMoveOpeningTap(
        scene,
        tappedObject,
        modelPoint,
      );

  void updateMoveWallPreview({
    required RenderScene scene,
    required RenderSceneObject wall,
    required RenderScenePoint point,
  }) =>
      _wallMoveHandler.updateMoveWallPreview(
        scene: scene,
        wall: wall,
        point: point,
      );

  Future<RenderSceneLoadResult> setWallAxisKeepingJoins({
    required RenderSceneObject wall,
    required RenderScenePoint start,
    required RenderScenePoint end,
  }) =>
      _wallMoveHandler.setWallAxisKeepingJoins(
        wall: wall,
        start: start,
        end: end,
      );

  void updateMoveOpeningPreview({
    required RenderScene scene,
    required RenderSceneObject opening,
    required RenderScenePoint point,
  }) =>
      _openingAndTrimHandler.updateMoveOpeningPreview(
        scene: scene,
        opening: opening,
        point: point,
      );

  void updateOpeningDraftPreview({
    required RenderScene scene,
    required RenderSceneObject hostWall,
    required RenderScenePoint point,
    required bool announce,
  }) =>
      _openingAndTrimHandler.updateOpeningDraftPreview(
        scene: scene,
        hostWall: hostWall,
        point: point,
        announce: announce,
      );

  Future<void> handleTrimExtendTap(
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) =>
      _openingAndTrimHandler.handleTrimExtendTap(tappedObject, modelPoint);

  Future<void> commitTrimExtend() => _openingAndTrimHandler.commitTrimExtend();

  Future<void> handleSurfaceTap(
    RenderScene scene,
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) =>
      _surfaceTapHandler.handleSurfaceTap(scene, tappedObject, modelPoint);

  String surfaceKindKey() => _surfaceTapHandler.surfaceKindKey();

  String surfaceKindLabel() => _surfaceTapHandler.surfaceKindLabel();

  int surfaceTargetKind() => _surfaceTapHandler.surfaceTargetKind();
}
