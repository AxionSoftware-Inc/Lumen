import 'package:flutter/material.dart';

import '../../../../app/composition/viewer_app_dependencies.dart';
import '../../../../app/settings/app_settings_model.dart';
import '../../../../core/application/concurrency/async_serial_queue.dart';
import '../../../../core/application/engine/viewer_project_session.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../../plugins/architectural_style_renderer/architectural_style_plugin.dart';
import '../../../../plugins/object_pattern_style/object_pattern_style_plugin.dart';
import '../../../authoring/application/authoring_command_service.dart';
import '../../../authoring/application/geometry/wall_authoring_geometry.dart';
import '../../../authoring/application/unified_scene_mutation_coordinator.dart';
import '../../../authoring/application/viewer_authoring_ports.dart';
import '../../../authoring/presentation/authoring_state_coordinator.dart';
import '../../../authoring/presentation/clipboard/bim_clipboard_service.dart';
import '../../../authoring/presentation/draft_confirm_coordinator.dart';
import '../../../authoring/presentation/levels/level_commands_controller.dart';
import '../../../authoring/presentation/tools/level_tool_controller.dart';
import '../../../authoring/presentation/tools/opening_tool_controller.dart';
import '../../../authoring/presentation/tools/stair_and_room_viewport_handlers.dart';
import '../../../authoring/presentation/tools/stair_tool_controller.dart';
import '../../../authoring/presentation/tools/surface_editing_viewport_handler.dart';
import '../../../authoring/presentation/tools/surface_tool_controller.dart';
import '../../../authoring/presentation/tools/trim_extend_tool_controller.dart';
import '../../../authoring/presentation/tools/viewport_input_coordinator.dart';
import '../../../authoring/presentation/tools/viewport_move_start_handlers.dart';
import '../../../authoring/presentation/tools/wall_drafting_viewport_handler.dart';
import '../../../authoring/presentation/tools/wall_editing_viewport_handler.dart';
import '../../../authoring/presentation/tools/wall_tool_controller.dart';
import '../../../authoring/presentation/viewer_draft_session_controller.dart';
import '../../../documentation/presentation/sheet_workspace_controller.dart';
import '../../../elements/presentation/inspector_controller.dart';
import '../../../families/application/family_authoring_gateway.dart';
import '../../../families/application/family_command_service.dart';
import '../../../projects/application/import/large_project_load_policy.dart';
import '../../../projects/application/project_lifecycle_service.dart';
import '../../../projects/application/project_persistence_service.dart';
import '../../../projects/application/project_session_controller.dart';
import '../../../projects/infrastructure/project_recovery_store.dart';
import '../../../projects/presentation/project_lifecycle_coordinator.dart';
import '../../../projects/presentation/project_model_import_coordinator.dart';
import '../../../projects/presentation/project_samples_coordinator.dart';
import '../../../projects/presentation/project_staged_loading_coordinator.dart';
import '../../../projects/presentation/project_storage_coordinator.dart';
import '../../application/navigation/view_navigation_coordinator.dart';
import '../../application/scene_view_service.dart';
import '../../application/workspace/view_workspace_store.dart';
import '../selection_controller.dart';
import '../viewport/render_scene_viewport_controller.dart';
import '../viewport/render_scene_viewport_types.dart';
import 'family_import_commands_controller.dart';
import 'project_views_coordinator.dart';
import 'view_commands_controller.dart';
import 'viewer_home_page.dart';
import 'viewer_view_state_coordinator.dart';
import 'viewer_workspace_ui_controller.dart';
import 'workspace_layout_builder.dart';
import 'workspace_plan_pick_resolver.dart';
import 'workspace_scene_interaction_coordinator.dart';
import 'workspace_section_controller.dart';
import 'workspace_coordinator_bundle.dart';
import 'workspace_session_state.dart';
import 'workspace_side_panel_host.dart';

void assembleUiCoordinators({
    required WorkspaceCoordinatorBundle bundle,
    required ViewerAppDependencies dependencies,
    required ProjectPersistenceService projectPersistence,
    required ViewerWorkspaceUiController uiController,
    required WorkspaceSessionState sessionState,
    required ViewerDraftSessionController draftSession,
    required RenderSceneViewportController viewportController,
    required InspectorController inspectorController,
    required WallToolController wallTool,
    required LevelToolController levelTool,
    required OpeningToolController openingTool,
    required SurfaceToolController surfaceTool,
    required StairToolController stairTool,
    required TrimExtendToolController trimTool,
    required ArchitecturalStyleController styleController,
    required ObjectStyleRegistry objectStyleRegistry,
    required SheetWorkspaceController sheetWorkspace,
    required ViewWorkspaceStore viewWorkspace,
    required GlobalKey projectPreviewBoundaryKey,
    required BuildContext Function() getContext,
    required ViewerHomePage Function() getWidget,
    required bool Function() isMounted,
    required void Function(VoidCallback) notifyState,
    required bool Function() engineBackedMode,
    required bool Function() workspaceBusy,
    required bool Function() snapDraftToGrid,
    required bool Function() isSurfaceAuthoring,
    required Set<String> Function() authoringPickKinds,
    required RenderSceneObject? Function(
      RenderScenePoint,
      Set<String>,
      double,
    ) resolvePlanPick,
    required void Function(ViewerAppSettings) applySettingsToWorkspace,
  }) {
    bundle.sidePanelBuilder = WorkspaceSidePanelBuilder(
      uiController: uiController,
      sessionState: sessionState,
      draftSession: draftSession,
      wallTool: wallTool,
      levelTool: levelTool,
      openingTool: openingTool,
      surfaceTool: surfaceTool,
      stairTool: stairTool,
      trimTool: trimTool,
      sheetWorkspace: sheetWorkspace,
      viewWorkspace: viewWorkspace,
      viewportController: viewportController,
      authoringCommands: bundle.authoringCommands,
      familyCommands: bundle.familyCommands,
      familyAssets: dependencies.familyAssets,
      objectStyleRegistry: objectStyleRegistry,
      availableKinds: (s) => bundle.authoringStateCoordinator.availableKinds(s),
      activeLevel: (s) => bundle.viewStateCoordinator.policy.activeLevel(s),
      draftCanConfirm: () => bundle.draftConfirmCoordinator.canConfirm,
      onSelectSidePanelTab: (tab) => bundle.layoutBuilder.selectSidePanelTab(tab),
      onPlaceSheetView: (v, x, y) =>
          bundle.projectViewsCoordinator.placeSheetView(v, x, y),
      onCreateSheet: () => bundle.projectViewsCoordinator.createSheet(),
      onVisibleKindsChanged: (k) =>
          bundle.authoringStateCoordinator.setVisibleKinds(k),
      onOpen3d: () => bundle.projectViewsCoordinator.open3dViewTab(),
      onOpenFloorPlan: (id) =>
          bundle.projectViewsCoordinator.openFloorPlanViewTab(id),
      onOpenElevation: (m) =>
          bundle.projectViewsCoordinator.openElevationViewTab(m),
      onOpenSection: (s) =>
          bundle.projectViewsCoordinator.openSectionViewTab(s),
      onCreateSection: () => bundle.sectionController.startSectionDrafting(),
      onDeleteSection: (s) =>
          bundle.sectionController.deleteSection(getContext(), s),
      onCreateCamera: () =>
          bundle.projectViewsCoordinator.createCamera3dViewTab(),
      onOpenViewTab: (t) => bundle.projectViewsCoordinator.openViewTab(t),
      onOpenRenderDialog: () => bundle.layoutBuilder.openRenderDialog(),
      onDeleteCameraView: (id) =>
          bundle.projectViewsCoordinator.deleteCameraView(id),
      onOpenSheet: (id) => bundle.projectViewsCoordinator.openSheetViewTab(id),
      onDeleteSheet: (id) => bundle.projectViewsCoordinator.deleteSheet(id),
      onDuplicateSheet: (id) =>
          bundle.projectViewsCoordinator.duplicateSheet(id),
      onOpenSchedule: (k) =>
          bundle.projectViewsCoordinator.openScheduleViewTab(k),
      onLoadInterior: ({bool background = false}) => bundle
          .stagedLoadingCoordinator
          .loadInteriorProjectDetails(background: background),
      onSetPlanViewRangeMeters: (v) =>
          bundle.sectionController.setPlanViewRangeMeters(v),
      onApplyEngineSceneResult: (
        result, {
        required String message,
        int? revealElementId,
        int? selectElementId,
      }) =>
          bundle.authoringStateCoordinator.applyEngineSceneResult(
        result,
        message: message,
        revealElementId: revealElementId,
        selectElementId: selectElementId,
      ),
      onClearSelection: () =>
          bundle.authoringStateCoordinator.clearSelection(),
      onCopySelectedElements: () =>
          bundle.viewCommandsController.copySelectedElements(),
      onSelectElementsByKind: (k) =>
          bundle.viewCommandsController.selectElementsByKind(k),
      onShowSelectByCategoryDialog: () =>
          bundle.viewCommandsController.showSelectByCategoryDialog(),
      onStartEditingSurfaceBoundary: (s) =>
          bundle.surfaceEditingHandler.startEditingSurfaceBoundary(s),
      onStartWallOpeningAuthoring: (w) =>
          bundle.surfaceEditingHandler.startWallOpeningAuthoring(w),
      onSetOrbitProjectionStyle: (s) =>
          bundle.viewCommandsController.setOrbitProjectionStyle(s),
      onFitCamera: () => bundle.viewCommandsController.fitCamera(),
      onShowSectionBoxDialog: () =>
          bundle.viewCommandsController.showSectionBoxDialog(),
      onApplyHumanEyeHeight: () =>
          bundle.layoutBuilder.applyHumanEyeHeight(),
      onSetDisplayStyle: (s) =>
          bundle.viewCommandsController.setDisplayStyle(s),
      onSyncOpeningDraft: () =>
          bundle.surfaceEditingHandler.syncOpeningDraft(),
      onSetSurfaceDrawMode: (m) =>
          bundle.authoringStateCoordinator.setSurfaceDrawMode(m),
      onUndoSurfaceDraft: () =>
          bundle.authoringStateCoordinator.undoSurfaceDraft(),
      onToggleBoundaryClosed: () =>
          bundle.authoringStateCoordinator.toggleBoundaryClosed(),
      onRepairWallJoins: () => bundle.surfaceEditingHandler.repairWallJoins(),
      onSetInteractionMode: (m) =>
          bundle.authoringStateCoordinator.setInteractionMode(m),
      onSetWallDrawMode: (mode) async =>
          bundle.authoringStateCoordinator.setWallDrawMode(mode),
      onConfirmDraft: () => bundle.draftConfirmCoordinator.confirmDraft(),
      onCancelDraft: () => bundle.draftConfirmCoordinator.cancelDraft(),
      notifyState: notifyState,
    );

    bundle.sceneInteractionCoordinator = WorkspaceSceneInteractionCoordinator(
      uiController: uiController,
      sessionState: sessionState,
      draftSession: draftSession,
      wallTool: wallTool,
      openingTool: openingTool,
      stairTool: stairTool,
      surfaceTool: surfaceTool,
      viewportController: viewportController,
      mutationCoordinator: bundle.mutationCoordinator,
      getContext: getContext,
      isMounted: isMounted,
      getSnapDraftToGrid: snapDraftToGrid,
      isSurfaceAuthoring: isSurfaceAuthoring,
      draftCanConfirm: () => bundle.draftConfirmCoordinator.canConfirm,
      selectedObject: (s) => bundle.authoringStateCoordinator.selectedObject(s),
      selectLevel: (l) => bundle.authoringStateCoordinator.selectLevel(l),
      showEditLevelDialog: (l) =>
          bundle.levelCommandsController.showEditLevelDialog(l),
      selectObject: (o) => bundle.authoringStateCoordinator.selectObject(o),
      pickLevelAtElevation: (s, p, {double toleranceMeters = 1.4}) =>
          bundle.viewStateCoordinator.policy.pickLevelAtElevation(
        s,
        p,
        toleranceMeters: toleranceMeters,
      ),
      setActiveLevel: (id) => bundle.viewStateCoordinator.setActiveLevel(id),
      deleteSelectedObject: () =>
          bundle.authoringStateCoordinator.deleteSelectedObject(),
      handleMoveLevelStart: (s, p, {pickedLevel}) =>
          bundle.moveStartHandlers.handleMoveLevelStart(
        s,
        p,
        pickedLevel: pickedLevel,
      ),
      handleMoveWallTap: (s, obj, p) =>
          bundle.moveStartHandlers.handleMoveWallTap(s, obj, p),
      handleMoveOpeningTap: (s, obj, p) =>
          bundle.wallEditingHandler.handleMoveOpeningTap(s, obj, p),
      handleMoveElementStart: (s, el, p) =>
          bundle.moveStartHandlers.handleMoveElementStart(s, el, p),
      wallDraftPoint: ({required rawPoint, required referenceStart}) =>
          bundle.surfaceEditingHandler.wallDraftPoint(
        rawPoint: rawPoint,
        referenceStart: referenceStart,
      ),
      syncWallArcDraft: () => bundle.wallDraftingHandler.syncWallArcDraft(),
      draftLinePoint: ({
        required rawPoint,
        required referenceStart,
        useOrthogonalSnap = true,
        excludeWallId,
      }) =>
          bundle.surfaceEditingHandler.draftLinePoint(
        rawPoint: rawPoint,
        referenceStart: referenceStart,
        useOrthogonalSnap: useOrthogonalSnap,
        excludeWallId: excludeWallId,
      ),
      resolveHostWall: (s, p) =>
          bundle.surfaceEditingHandler.resolveHostWall(s, p),
      updateOpeningDraftPreview: ({
        required scene,
        required hostWall,
        required point,
        bool announce = true,
      }) =>
          bundle.wallEditingHandler.updateOpeningDraftPreview(
        scene: scene,
        hostWall: hostWall,
        point: point,
        announce: announce,
      ),
      updateRoomPlacementPreview: (d) => bundle.roomHandler.updatePreview(d),
      findWallNearPlanPoint: (s, p, {double toleranceMeters = 0.45}) =>
          WorkspacePlanPickResolver.findWallNearPlanPoint(
        s,
        p,
        activeLevelId: sessionState.activeLevelId,
        toleranceMeters: toleranceMeters,
      ),
      syncOpeningDraft: () => bundle.surfaceEditingHandler.syncOpeningDraft(),
      surfaceBoundarySnap: (p) =>
          bundle.surfaceEditingHandler.surfaceBoundarySnap(p),
      syncSurfaceDraftPreview: () =>
          bundle.surfaceEditingHandler.syncSurfaceDraftPreview(),
      beginSurfaceBoundarySegment: (p) =>
          bundle.surfaceEditingHandler.beginSurfaceBoundarySegment(p),
      updateSectionDraftPreview: (start, end) =>
          bundle.sectionController.updateSectionDraftPreview(start, end),
      handleSceneHover: (d) => bundle.inputCoordinator.handleSceneHover(d),
      updateMoveLevelPreview: ({required scene, required point}) =>
          bundle.wallEditingHandler.updateMoveLevelPreview(
        scene: scene,
        point: point,
      ),
      updateMoveWallPreview: ({
        required scene,
        required wall,
        required point,
      }) =>
          bundle.wallEditingHandler.updateMoveWallPreview(
        scene: scene,
        wall: wall,
        point: point,
      ),
      updateMoveOpeningPreview: ({
        required scene,
        required opening,
        required point,
      }) =>
          bundle.wallEditingHandler.updateMoveOpeningPreview(
        scene: scene,
        opening: opening,
        point: point,
      ),
      updateSurfaceBoundarySegment: (p, {bool announce = true}) =>
          bundle.surfaceEditingHandler.updateSurfaceBoundarySegment(
        p,
        announce: announce,
      ),
      handleBoundaryEditDragStart: (p) =>
          bundle.surfaceEditingHandler.handleBoundaryEditDragStart(p),
      handleBoundaryEditDragUpdate: (p) =>
          bundle.surfaceEditingHandler.handleBoundaryEditDragUpdate(p),
      handleBoundaryEditDragEnd: () =>
          bundle.surfaceEditingHandler.handleBoundaryEditDragEnd(),
      commitWallArc: () => bundle.wallDraftingHandler.commitWallArc(),
      commitWallRectangle: () =>
          bundle.wallDraftingHandler.commitWallRectangle(),
      commitWallDraft: ({required bool autoContinue}) =>
          bundle.wallDraftingHandler.commitWallDraft(autoContinue: autoContinue),
      confirmDraft: () => bundle.draftConfirmCoordinator.confirmDraft(),
      commitOpeningDraft: (s, w) =>
          bundle.surfaceEditingHandler.commitOpeningDraft(s, w),
      commitSurfaceBoundarySegment: (p) =>
          bundle.surfaceEditingHandler.commitSurfaceBoundarySegment(p),
      commitSectionDraft: (start, end) =>
          bundle.sectionController.commitSectionDraft(
        start,
        end,
        context: isMounted() ? getContext() : null,
      ),
      commitStairDraft: () => bundle.stairHandler.commitDraft(),
      commitRoomPlacement: ({point}) => bundle.roomHandler.commitPlacement(
        point: point,
        context: isMounted() ? getContext() : null,
      ),
      clearDraft: () => bundle.authoringStateCoordinator.clearDraft(),
      snapPoint: (p) => bundle.surfaceEditingHandler.snapPoint(p),
      setWallAxisKeepingJoins: ({
        required wall,
        required start,
        required end,
      }) =>
          bundle.wallEditingHandler.setWallAxisKeepingJoins(
        wall: wall,
        start: start,
        end: end,
      ),
      applySceneChange: (
        nextScene, {
        required String message,
        bool authoritative = true,
        int? revealElementId,
        int? selectElementId,
      }) =>
          bundle.authoringStateCoordinator.applySceneChange(
        nextScene,
        message: message,
        authoritative: authoritative,
        revealElementId: revealElementId,
        selectElementId: selectElementId,
      ),
      notifyState: notifyState,
    );

    bundle.layoutBuilder = WorkspaceLayoutBuilder(
      uiController: uiController,
      sessionState: sessionState,
      draftSession: draftSession,
      openingTool: openingTool,
      surfaceTool: surfaceTool,
      viewportController: viewportController,
      sheetWorkspace: sheetWorkspace,
      viewWorkspace: viewWorkspace,
      inspectorController: inspectorController,
      styleController: styleController,
      sidePanelBuilder: bundle.sidePanelBuilder,
      sceneInteractions: bundle.sceneInteractionCoordinator,
      projectPersistence: projectPersistence,
      dependencies: dependencies,
      projectPreviewBoundaryKey: projectPreviewBoundaryKey,
      getContext: getContext,
      getWidget: getWidget,
      isMounted: isMounted,
      getActiveViewTabId: () => viewWorkspace.activeTabId,
      getOpenedViewTabs: () => viewWorkspace.tabs,
      isEngineBacked: engineBackedMode,
      isWorkspaceBusy: workspaceBusy,
      isSurfaceAuthoring: isSurfaceAuthoring,
      getAuthoringPickKinds: authoringPickKinds,
      getSheetViewScenes: () => viewWorkspace.sheetScenes,
      getSheetSourceScene: () => viewWorkspace.sheetSourceScene,
      canUndoDraft: () => surfaceTool.canUndo,
      draftCanConfirm: () => bundle.draftConfirmCoordinator.canConfirm,
      sceneForViewport: (s) =>
          bundle.viewStateCoordinator.policy.sceneForViewport(s),
      openedViewTabById: viewWorkspace.tabById,
      handleEscapePressed: () =>
          bundle.projectLifecycleCoordinator.handleEscapePressed(),
      rotateSelectedObject: () =>
          bundle.authoringStateCoordinator.rotateSelectedObject(),
      redoProject: () => bundle.projectStorageCoordinator.redoProject(),
      deleteSelectedObject: () =>
          bundle.authoringStateCoordinator.deleteSelectedObject(),
      selectOpenedViewTab: (id) =>
          bundle.projectViewsCoordinator.selectOpenedViewTab(id),
      closeOpenedViewTab: (id) =>
          bundle.projectViewsCoordinator.closeOpenedViewTab(id),
      setInteractionMode: (m) =>
          bundle.authoringStateCoordinator.setInteractionMode(m),
      setViewCubeView: (v) =>
          bundle.viewCommandsController.setViewCubeView(v),
      previewViewCubeOrbit: (v) =>
          bundle.viewCommandsController.previewViewCubeOrbit(v),
      handleSceneTap: (d) => bundle.inputCoordinator.handleSceneTap(d),
      handleSceneHover: (d) => bundle.inputCoordinator.handleSceneHover(d),
      resolvePlanPick: resolvePlanPick,
      moveSelectedLevelElevation: (l, e) =>
          bundle.levelCommandsController.moveSelectedLevelElevation(l, e),
      setProjectionMode: (m) =>
          bundle.viewCommandsController.setProjectionMode(m),
      setDisplayStyle: (s) =>
          bundle.viewCommandsController.setDisplayStyle(s),
      updateActiveViewScale: (d) =>
          bundle.projectViewsCoordinator.updateActiveViewScale(d),
      undoSurfaceDraft: () =>
          bundle.authoringStateCoordinator.undoSurfaceDraft(),
      toggleBoundaryClosed: () =>
          bundle.authoringStateCoordinator.toggleBoundaryClosed(),
      confirmDraft: () => bundle.draftConfirmCoordinator.confirmDraft(),
      clearDraft: () => bundle.authoringStateCoordinator.clearDraft(),
      undoProject: () => bundle.projectStorageCoordinator.undoProject(),
      placeSheetView: (v, x, y) =>
          bundle.projectViewsCoordinator.placeSheetView(v, x, y),
      closeActiveSheet: () =>
          bundle.projectViewsCoordinator.closeActiveSheet(),
      exportActiveSheetPdf: () =>
          bundle.projectStorageCoordinator.exportActiveSheetPdf(),
      openViewFromReference: (r) =>
          bundle.projectViewsCoordinator.openViewFromReference(r),
      reloadCurrentScene: () =>
          bundle.projectLifecycleCoordinator.reloadCurrentScene(),
      saveCurrentProject: () =>
          bundle.projectStorageCoordinator.saveCurrentProject(),
      importIfc: () => bundle.modelImportCoordinator.importModelFile(),
      exportIfc: () => bundle.projectStorageCoordinator.exportIfc(),
      showImportModal: () =>
          bundle.familyImportCommands.showImportModal(getContext()),
      loadFamilyIntoProject: () =>
          bundle.familyImportCommands.loadFamilyIntoProject(getContext()),
      openMaterialManager: () =>
          bundle.projectStorageCoordinator.openMaterialManager(),
      showProjectUnitsDialog: () =>
          bundle.projectStorageCoordinator.showProjectUnitsDialog(),
      requestReturnToStart: () =>
          bundle.projectStorageCoordinator.requestReturnToStart(),
      applySettingsToWorkspace: applySettingsToWorkspace,
      setOrbitProjectionStyle: (s) =>
          bundle.viewCommandsController.setOrbitProjectionStyle(s),
      createCamera3dViewTab: () =>
          bundle.projectViewsCoordinator.createCamera3dViewTab(),
      clearSelection: () =>
          bundle.authoringStateCoordinator.clearSelection(),
      notifyState: notifyState,
    );

    bundle.sectionController = WorkspaceSectionController(
      uiController: uiController,
      sessionState: sessionState,
      draftSession: draftSession,
      viewportController: viewportController,
      getSnapDraftToGrid: snapDraftToGrid,
      snapPoint: (p) => bundle.surfaceEditingHandler.snapPoint(p),
      sceneForViewport: (s) =>
          bundle.viewStateCoordinator.policy.sceneForViewport(s),
      setProjectionMode: (m) =>
          bundle.viewCommandsController.setProjectionMode(m),
      setInteractionMode: (m) =>
          bundle.authoringStateCoordinator.setInteractionMode(m),
      openSectionViewTab: (s) =>
          bundle.projectViewsCoordinator.openSectionViewTab(s),
      closeOpenedViewTab: (id) =>
          bundle.projectViewsCoordinator.closeOpenedViewTab(id),
      markProjectDirty: () => sessionState.projectHasChanges = true,
      notifyState: notifyState,
    );
}
