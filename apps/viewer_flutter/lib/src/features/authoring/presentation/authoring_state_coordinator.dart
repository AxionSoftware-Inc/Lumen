import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/application/concurrency/async_serial_queue.dart';
import '../../../core/application/engine/viewer_project_session.dart';
import '../../../core/application/render_scene/render_scene_models.dart';
import '../../../core/application/render_scene/render_scene_wall_metrics.dart';
import '../../elements/application/bim_element_registry.dart';
import '../../viewer/application/workspace/view_workspace_store.dart';
import '../../viewer/presentation/selection_controller.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../viewer/presentation/workspace/workspace_chrome.dart';
import '../../viewer/presentation/workspace/workspace_session_state.dart';
import '../application/authoring_command_service.dart';
import 'authoring_element_actions.dart';
import 'authoring_mode_coordinator.dart';
import 'authoring_workspace_bridge.dart';
import 'scene_commit_presenter.dart';
import 'tools/level_tool_controller.dart';
import 'tools/opening_tool_controller.dart';
import 'tools/stair_tool_controller.dart';
import 'tools/surface_tool_controller.dart';
import 'tools/trim_extend_tool_controller.dart';
import 'tools/wall_tool_controller.dart';
import 'viewer_draft_session_controller.dart';

/// Coordinates selection, visibility, tool-mode switching, draft clearing,
/// and authoritative scene mutation application.
class AuthoringStateCoordinator {
  AuthoringStateCoordinator({
    required this.bridge,
    required this.hub,
  });

  final AuthoringWorkspaceBridge bridge;
  final AuthoringCoordinatorHub hub;

  ViewerWorkspaceUiController get uiController => bridge.uiController;
  WorkspaceSessionState get sessionState => bridge.sessionState;
  ViewerDraftSessionController get draftSession => bridge.draftSession;
  WallToolController get wallTool => bridge.wallTool;
  LevelToolController get levelTool => bridge.levelTool;
  OpeningToolController get openingTool => bridge.openingTool;
  SurfaceToolController get surfaceTool => bridge.surfaceTool;
  StairToolController get stairTool => bridge.stairTool;
  TrimExtendToolController get trimTool => bridge.trimTool;
  RenderSceneViewportController get viewportController =>
      bridge.viewportController;
  SelectionController get selectionController => bridge.selectionController;
  AuthoringCommandService get authoringCommands => bridge.authoringCommands;
  ViewWorkspaceStore get viewWorkspace => bridge.viewWorkspace;
  AsyncSerialQueue get sceneCommitQueue => bridge.sceneCommitQueue;
  bool Function() get isMounted => bridge.isMounted;
  bool isEngineBacked() => bridge.isEngineBacked;
  ViewerEngineSession? getEngineRepository() => bridge.engineRepository;
  RenderSceneLevel? activeLevel(RenderScene scene) => bridge.activeLevel(scene);
  RenderSceneLevel? nextHigherLevel(RenderScene scene, int baseLevelId) =>
      bridge.nextHigherLevel(scene, baseLevelId);
  Future<void> setActiveLevel(int levelId) => bridge.setActiveLevel(levelId);
  Future<void> setProjectionMode(RenderSceneProjectionMode mode) =>
      bridge.setProjectionMode(mode);
  void syncSurfaceDraftPreview() => hub.surfaceEditing.syncSurfaceDraftPreview();
  void syncSurfaceDraftFromWalls(RenderScene scene) =>
      hub.surfaceEditing.syncSurfaceDraftFromWalls(scene);
  void syncWallArcDraft() => hub.wallDrafting.syncWallArcDraft();
  int? resolveInitialLevelId(RenderScene scene, {int? preferred}) =>
      bridge.resolveInitialLevelId(scene, preferred: preferred);
  Set<String> defaultVisibleKindsForProjection(RenderScene scene) =>
      bridge.defaultVisibleKindsForProjection(scene);
  Set<String> sanitizeVisibleKinds({
    required RenderScene scene,
    required Set<String> visibleKinds,
  }) =>
      bridge.sanitizeVisibleKinds(scene: scene, visibleKinds: visibleKinds);
  Set<String> ensurePlanCoreVisibility(Set<String> kinds, RenderScene scene) =>
      bridge.ensurePlanCoreVisibility(kinds, scene);
  RenderScene sceneForViewport(RenderScene scene) =>
      bridge.sceneForViewport(scene);
  void scheduleRecoveryAutosave() => bridge.scheduleRecoveryAutosave();
  RenderScene mergeCustomizationsIntoScene(RenderScene baseScene) =>
      bridge.mergeCustomizationsIntoScene(baseScene);
  void Function(VoidCallback fn) get notifyState => bridge.notifyState;

  late final AuthoringSceneCommitPresenter _sceneCommitPresenter =
      AuthoringSceneCommitPresenter(
    uiController: uiController,
    sessionState: sessionState,
    viewportController: viewportController,
    viewWorkspace: viewWorkspace,
    sceneCommitQueue: sceneCommitQueue,
    selectedObject: selectedObject,
    resolveInitialLevelId: resolveInitialLevelId,
    defaultVisibleKindsForProjection: defaultVisibleKindsForProjection,
    sanitizeVisibleKinds: sanitizeVisibleKinds,
    ensurePlanCoreVisibility: ensurePlanCoreVisibility,
    sceneForViewport: sceneForViewport,
    scheduleRecoveryAutosave: scheduleRecoveryAutosave,
    mergeCustomizationsIntoScene: mergeCustomizationsIntoScene,
    notifyState: notifyState,
  );

  late final AuthoringElementActions _elementActions = AuthoringElementActions(
    uiController: uiController,
    sessionState: sessionState,
    surfaceTool: surfaceTool,
    viewportController: viewportController,
    authoringCommands: authoringCommands,
    isEngineBacked: isEngineBacked,
    getEngineRepository: getEngineRepository,
    syncSurfaceDraftPreview: syncSurfaceDraftPreview,
    syncSurfaceDraftFromWalls: syncSurfaceDraftFromWalls,
    selectedObject: selectedObject,
    applyEngineSceneResult: applyEngineSceneResult,
    applySceneChange: applySceneChange,
    notifyState: notifyState,
  );

  late final AuthoringModeCoordinator _modeCoordinator =
      AuthoringModeCoordinator(
    uiController: uiController,
    sessionState: sessionState,
    draftSession: draftSession,
    wallTool: wallTool,
    openingTool: openingTool,
    surfaceTool: surfaceTool,
    stairTool: stairTool,
    viewportController: viewportController,
    authoringCommands: authoringCommands,
    isMounted: isMounted,
    isEngineBacked: isEngineBacked,
    getEngineRepository: getEngineRepository,
    activeLevel: activeLevel,
    nextHigherLevel: nextHigherLevel,
    setProjectionMode: setProjectionMode,
    syncWallArcDraft: syncWallArcDraft,
    selectedObject: selectedObject,
    clearDraft: clearDraft,
    prepareAutomaticFlatRoof: prepareAutomaticFlatRoof,
    primeOpeningDraftFromObject: primeOpeningDraftFromObject,
    applyEngineSceneResult: applyEngineSceneResult,
    notifyState: notifyState,
  );

  Future<void> setVisibleKinds(Set<String> kinds) async {
    notifyState(() {
      sessionState.visibleKinds = kinds;
      sessionState.usesProjectionDefaultVisibility = false;
      uiController.statusMessage =
          kinds.isEmpty ? 'Showing all categories' : 'Updated category filter';
    });

    await viewportController.setVisibleKinds(kinds);
  }

  Future<void> selectObject(RenderSceneObject object) async {
    final id = object.elementId?.toString();

    notifyState(() {
      uiController.showSidePanel = true;
      uiController.sidePanelTab = WorkspaceSidePanelTab.inspector;
      uiController.statusMessage = id == null
          ? 'Selected ${prettySceneKind(object.kind)}'
          : 'Selected ${prettySceneKind(object.kind)} #$id';
    });

    if (id == null || !viewportController.selectedElementIds.contains(id)) {
      await selectionController.selectObject(object);
    } else {
      await viewportController.highlightElement(id);
    }
  }

  Future<void> clearSelection() async {
    viewportController.setSelectedDatumGuideId(null);
    notifyState(() {
      uiController.showSidePanel = true;
      uiController.sidePanelTab = WorkspaceSidePanelTab.projectBrowser;
      uiController.statusMessage = 'Selection cleared';
    });

    await selectionController.clear();
  }

  Future<void> selectLevel(RenderSceneLevel level) async {
    viewportController.setSelectedDatumGuideId('level:${level.levelId}');
    await setActiveLevel(level.levelId);
    if (!isMounted()) {
      return;
    }
    notifyState(() {
      uiController.showSidePanel = true;
      uiController.sidePanelTab = WorkspaceSidePanelTab.inspector;
      uiController.statusMessage = 'Selected ${level.name}';
      uiController.editStatusMessage =
          '${level.name}: ${sessionState.units.formatLength(level.elevationMeters)}. Edit it in Inspector or drag the level line.';
    });
    await selectionController.selectLevel(level.levelId);
  }

  Future<void> setInteractionMode(RenderSceneInteractionMode mode) =>
      _modeCoordinator.setInteractionMode(mode);

  Future<void> setWallDrawMode(WallDrawMode mode) =>
      _modeCoordinator.setWallDrawMode(mode);

  Future<void> prepareAutomaticFlatRoof() =>
      _elementActions.prepareAutomaticFlatRoof();

  void setSurfaceDrawMode(RenderSceneSurfaceDrawMode value) =>
      _elementActions.setSurfaceDrawMode(value);

  void undoSurfaceDraft() => _elementActions.undoSurfaceDraft();

  void toggleBoundaryClosed() => _elementActions.toggleBoundaryClosed();

  Future<void> clearDraft() async {
    final scene = sessionState.scene;
    final level = scene == null ? null : activeLevel(scene);
    wallTool.reset();
    levelTool.reset();
    openingTool.reset();
    surfaceTool.reset(
      levelElevation: level?.elevationMeters ?? 0.0,
      defaultHeight: level?.defaultWallHeightMeters ??
          RenderSceneWallMetrics.defaultWallHeightMeters,
    );
    stairTool.reset();
    trimTool.reset();
    notifyState(() {
      draftSession.draftWallStart = null;
      draftSession.draftWallEnd = null;
      draftSession.draftSectionStart = null;
      draftSession.draftSectionEnd = null;
      draftSession.draftMoveTarget = null;
      draftSession.draftRoom = null;
      draftSession.draftRoomPoint = null;
      draftSession.draftRoomValid = false;
      draftSession.moveAnchorPoint = null;
      draftSession.moveWallOriginalStart = null;
      draftSession.moveWallOriginalEnd = null;
      draftSession.draftWallArcGeometry = null;
      draftSession.draftMoveElementPoint = null;
      draftSession.draftMoveLevelId = null;
      draftSession.moveLevelOriginalElevation = null;
      draftSession.wallMoveMode = WallMoveMode.translate;
      draftSession.openingGestureActive = false;
      draftSession.editingSurfaceTarget = null;
      draftSession.draggingSurfaceVertexIndex = null;
    });

    viewportController.clearDraft();
  }

  Future<void> rotateSelectedObject({double angleDegrees = 90.0}) =>
      _elementActions.rotateSelectedObject(angleDegrees: angleDegrees);

  Future<void> deleteSelectedObject() =>
      _elementActions.deleteSelectedObject();

  Future<void> applySceneChange(
    RenderScene nextScene, {
    required String message,
    bool authoritative = false,
    int? revealElementId,
    int? selectElementId,
  }) =>
      _sceneCommitPresenter.applySceneChange(
        nextScene,
        message: message,
        authoritative: authoritative,
        revealElementId: revealElementId,
        selectElementId: selectElementId,
      );

  Future<void> applySceneChangeNow(
    RenderScene nextScene, {
    required String message,
    bool authoritative = false,
    int? revealElementId,
    int? selectElementId,
    required int sceneDataRevision,
  }) =>
      _sceneCommitPresenter.applySceneChangeNow(
        nextScene,
        message: message,
        authoritative: authoritative,
        revealElementId: revealElementId,
        selectElementId: selectElementId,
        sceneDataRevision: sceneDataRevision,
      );

  Future<void> applyEngineSceneResult(
    RenderSceneLoadResult result, {
    required String message,
    int? revealElementId,
    int? selectElementId,
  }) =>
      _sceneCommitPresenter.applyEngineSceneResult(
        result,
        message: message,
        revealElementId: revealElementId,
        selectElementId: selectElementId,
      );

  RenderSceneObject? selectedObject(RenderScene? scene) {
    if (scene == null) {
      return null;
    }

    final selectedId = viewportController.selectedElementId;
    if (selectedId == null) {
      return null;
    }

    final parsedId = int.tryParse(selectedId);
    return scene.objectById(parsedId);
  }

  void primeOpeningDraftFromObject(RenderSceneObject object) {
    openingTool.loadFromMetadata(object.metadata);
  }

  List<String> availableKinds(RenderScene? scene) {
    if (scene == null) {
      return <String>[];
    }

    final available = scene.kindCounts.keys.toSet();
    final ordered = <String>[
      for (final kind in BimElementRegistry.standard.coreKindOrder)
        if (available.contains(kind)) kind,
      for (final kind in available)
        if (!BimElementRegistry.standard.coreKindOrder.contains(kind)) kind,
    ];

    return ordered;
  }
}
