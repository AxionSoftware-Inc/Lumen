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

void assembleAuthoringHandlers({
    required WorkspaceCoordinatorBundle bundle,
    required ViewerWorkspaceUiController uiController,
    required WorkspaceSessionState sessionState,
    required ViewerDraftSessionController draftSession,
    required RenderSceneViewportController viewportController,
    required SelectionController selectionController,
    required WallToolController wallTool,
    required LevelToolController levelTool,
    required OpeningToolController openingTool,
    required SurfaceToolController surfaceTool,
    required StairToolController stairTool,
    required TrimExtendToolController trimTool,
    required ViewWorkspaceStore viewWorkspace,
    required AsyncSerialQueue sceneCommitQueue,
    required double defaultWallThicknessMeters,
    required double defaultWallHeightMeters,
    required BuildContext Function() getContext,
    required bool Function() isMounted,
    required void Function(VoidCallback) notifyState,
    required ViewerEngineSession? Function() engineRepository,
    required bool Function() engineBackedMode,
    required bool Function() snapDraftToGrid,
    required double Function() gridStepMeters,
    required void Function(String) traceAndroidMutation,
    required RenderSceneObject? Function(
      RenderScenePoint,
      Set<String>,
      double,
    ) resolvePlanPick,
    required RenderScene Function(RenderScene) mergeCustomizationsIntoScene,
    required WallSnapIndex? Function() getWallSnapIndex,
    required RenderScene? Function() getWallSnapIndexScene,
    required int? Function() getWallSnapIndexLevelId,
    required int? Function() getWallSnapIndexExcludeWallId,
    required void Function(WallSnapIndex?, RenderScene?, int?, int?)
        setWallSnapIndexCache,
  }) {
    bundle.stairHandler = StairViewportHandler(
      uiController: uiController,
      sessionState: sessionState,
      stairTool: stairTool,
      viewportController: viewportController,
      authoringCommands: bundle.authoringCommands,
      isEngineBacked: () => engineBackedMode() && engineRepository() != null,
      activeLevel: (s) => bundle.viewStateCoordinator.policy.activeLevel(s),
      nextHigherLevel: (s, id) =>
          bundle.viewStateCoordinator.policy.nextHigherLevel(s, id),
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
      applyEngineSceneResult: (result, {required String message}) =>
          bundle.authoringStateCoordinator.applyEngineSceneResult(
        result as RenderSceneLoadResult,
        message: message,
      ),
      clearDraft: () => bundle.authoringStateCoordinator.clearDraft(),
      notifyState: notifyState,
    );

    bundle.roomHandler = RoomViewportHandler(
      uiController: uiController,
      sessionState: sessionState,
      draftSession: draftSession,
      viewportController: viewportController,
      mutationCoordinator: bundle.mutationCoordinator,
      clearDraft: () => bundle.authoringStateCoordinator.clearDraft(),
      notifyState: notifyState,
    );

    bundle.wallDraftingHandler = WallDraftingViewportHandler(
      uiController: uiController,
      sessionState: sessionState,
      wallTool: wallTool,
      viewportController: viewportController,
      authoringCommands: bundle.authoringCommands,
      defaultWallThicknessMeters: defaultWallThicknessMeters,
      isMounted: isMounted,
      isEngineBacked: engineBackedMode,
      getEngineRepository: engineRepository,
      activeLevel: (s) => bundle.viewStateCoordinator.policy.activeLevel(s),
      activeLevelElevation: (s) =>
          bundle.viewStateCoordinator.policy.activeLevelElevation(s),
      activeLevelDefaultWallHeight: (s) =>
          bundle.viewStateCoordinator.policy.activeLevelDefaultWallHeight(
        s,
        fallbackMeters: defaultWallHeightMeters,
      ),
      nextHigherLevel: (s, id) =>
          bundle.viewStateCoordinator.policy.nextHigherLevel(s, id),
      wallDraftPoint: ({required rawPoint, required referenceStart}) =>
          bundle.surfaceEditingHandler.wallDraftPoint(
        rawPoint: rawPoint,
        referenceStart: referenceStart,
      ),
      traceAndroidMutation: traceAndroidMutation,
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

    bundle.moveStartHandlers = ViewportMoveStartHandlers(
      uiController: uiController,
      sessionState: sessionState,
      draftSession: draftSession,
      levelTool: levelTool,
      viewportController: viewportController,
      mutationCoordinator: bundle.mutationCoordinator,
      selectedObject: (s) => bundle.authoringStateCoordinator.selectedObject(s),
      activeLevel: (s) => bundle.viewStateCoordinator.policy.activeLevel(s),
      activeLevelDefaultWallHeight: (s) =>
          bundle.viewStateCoordinator.policy.activeLevelDefaultWallHeight(
        s,
        fallbackMeters: defaultWallHeightMeters,
      ),
      pickLevelAtElevation: (s, p, {double toleranceMeters = 1.4}) =>
          bundle.viewStateCoordinator.policy.pickLevelAtElevation(
        s,
        p,
        toleranceMeters: toleranceMeters,
      ),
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
      setProjectionMode: (m) =>
          bundle.viewCommandsController.setProjectionMode(m),
      selectObject: (o) => bundle.authoringStateCoordinator.selectObject(o),
      draftCanConfirm: () => bundle.draftConfirmCoordinator.canConfirm,
      confirmDraft: () => bundle.draftConfirmCoordinator.confirmDraft(),
      clearDraft: () => bundle.authoringStateCoordinator.clearDraft(),
      notifyState: notifyState,
    );

    bundle.draftConfirmCoordinator = DraftConfirmCoordinator(
      uiController: uiController,
      sessionState: sessionState,
      draftSession: draftSession,
      wallTool: wallTool,
      levelTool: levelTool,
      openingTool: openingTool,
      surfaceTool: surfaceTool,
      stairTool: stairTool,
      trimTool: trimTool,
      viewportController: viewportController,
      authoringCommands: bundle.authoringCommands,
      mutationCoordinator: bundle.mutationCoordinator,
      isMounted: isMounted,
      isEngineBacked: engineBackedMode,
      getEngineRepository: engineRepository,
      selectedObject: (s) => bundle.authoringStateCoordinator.selectedObject(s),
      setInteractionMode: (m) =>
          bundle.authoringStateCoordinator.setInteractionMode(m),
      clearDraft: () => bundle.authoringStateCoordinator.clearDraft(),
      commitLevelDraft: () => bundle.moveStartHandlers.commitLevelDraft(),
      commitStairDraft: () => bundle.stairHandler.commitDraft(),
      commitOpeningDraft: (s, w) =>
          bundle.surfaceEditingHandler.commitOpeningDraft(s, w),
      commitTrimExtend: () => bundle.wallEditingHandler.commitTrimExtend(),
      commitRoomPlacement: ({point}) => bundle.roomHandler.commitPlacement(
        point: point,
        context: isMounted() ? getContext() : null,
      ),
      commitEditingSurfaceBoundary: () =>
          bundle.surfaceEditingHandler.commitEditingSurfaceBoundary(),
      commitSectionDraft: (start, end) =>
          bundle.sectionController.commitSectionDraft(
        start,
        end,
        context: isMounted() ? getContext() : null,
      ),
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
      roomPolygonForPickedWalls: (s, ids) =>
          bundle.surfaceEditingHandler.roomPolygonForPickedWalls(s, ids),
      surfaceProfilePointsForCommit: () =>
          bundle.surfaceEditingHandler.surfaceProfilePointsForCommit(),
      surfaceTargetKind: () => bundle.wallEditingHandler.surfaceTargetKind(),
      surfaceKindLabel: () => bundle.wallEditingHandler.surfaceKindLabel(),
      levelElevationForActiveSurface: (s) =>
          bundle.surfaceEditingHandler.levelElevationForActiveSurface(s),
      applyEngineSceneResult: (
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

    bundle.inputCoordinator = ViewportInputCoordinator(
      uiController: uiController,
      sessionState: sessionState,
      draftSession: draftSession,
      wallTool: wallTool,
      levelTool: levelTool,
      openingTool: openingTool,
      surfaceTool: surfaceTool,
      stairTool: stairTool,
      viewportController: viewportController,
      getSnapDraftToGrid: snapDraftToGrid,
      snapPoint: (p) => bundle.surfaceEditingHandler.snapPoint(p),
      selectedObject: (s) => bundle.authoringStateCoordinator.selectedObject(s),
      pickLevelAtElevation: (s, p, {double toleranceMeters = 1.4}) =>
          bundle.viewStateCoordinator.policy.pickLevelAtElevation(
        s,
        p,
        toleranceMeters: toleranceMeters,
      ),
      selectLevel: (l) => bundle.authoringStateCoordinator.selectLevel(l),
      setActiveLevel: (id) => bundle.viewStateCoordinator.setActiveLevel(id),
      selectObject: (o) => bundle.authoringStateCoordinator.selectObject(o),
      clearSelection: () => bundle.authoringStateCoordinator.clearSelection(),
      openElevationViewTab: (m) =>
          bundle.projectViewsCoordinator.openElevationViewTab(m),
      openSectionViewTab: (s) =>
          bundle.projectViewsCoordinator.openSectionViewTab(s),
      handleAddWallTap: (p) => bundle.wallDraftingHandler.handleAddWallTap(p),
      handleAddLevelTap: (p) => bundle.moveStartHandlers.handleAddLevelTap(p),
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
      handleTrimExtendTap: (obj, p) =>
          bundle.wallEditingHandler.handleTrimExtendTap(obj, p),
      updateRoomPlacementPreview: (d) => bundle.roomHandler.updatePreview(d),
      commitRoomPlacement: ({point}) => bundle.roomHandler.commitPlacement(
        point: point,
        context: isMounted() ? getContext() : null,
      ),
      handleSurfaceTap: (s, obj, p) =>
          bundle.wallEditingHandler.handleSurfaceTap(s, obj, p),
      handleAddStairTap: (p) => bundle.stairHandler.handleTap(p),
      handleAddSectionTap: (p) =>
          bundle.sectionController.handleAddSectionTap(p),
      wallDraftPoint: ({required rawPoint, required referenceStart}) =>
          bundle.surfaceEditingHandler.wallDraftPoint(
        rawPoint: rawPoint,
        referenceStart: referenceStart,
      ),
      levelDraftPoint: ({required rawPoint, required referenceStart}) =>
          bundle.moveStartHandlers.levelDraftPoint(
        rawPoint: rawPoint,
        referenceStart: referenceStart,
      ),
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
      syncWallArcDraft: () => bundle.wallDraftingHandler.syncWallArcDraft(),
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
      commitOpeningDraft: (s, w) =>
          bundle.surfaceEditingHandler.commitOpeningDraft(s, w),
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
      surfaceBoundarySnap: (p) =>
          bundle.surfaceEditingHandler.surfaceBoundarySnap(p),
      syncSurfaceDraftPreview: () =>
          bundle.surfaceEditingHandler.syncSurfaceDraftPreview(),
      updateSectionDraftPreview: (start, end) =>
          bundle.sectionController.updateSectionDraftPreview(start, end),
      notifyState: notifyState,
    );

    bundle.authoringStateCoordinator = AuthoringStateCoordinator(
      uiController: uiController,
      sessionState: sessionState,
      draftSession: draftSession,
      wallTool: wallTool,
      levelTool: levelTool,
      openingTool: openingTool,
      surfaceTool: surfaceTool,
      stairTool: stairTool,
      trimTool: trimTool,
      viewportController: viewportController,
      selectionController: selectionController,
      authoringCommands: bundle.authoringCommands,
      viewWorkspace: viewWorkspace,
      sceneCommitQueue: sceneCommitQueue,
      isMounted: isMounted,
      isEngineBacked: engineBackedMode,
      getEngineRepository: engineRepository,
      activeLevel: (s) => bundle.viewStateCoordinator.policy.activeLevel(s),
      nextHigherLevel: (s, id) =>
          bundle.viewStateCoordinator.policy.nextHigherLevel(s, id),
      setActiveLevel: (id) => bundle.viewStateCoordinator.setActiveLevel(id),
      setProjectionMode: (m) =>
          bundle.viewCommandsController.setProjectionMode(m),
      syncSurfaceDraftPreview: () =>
          bundle.surfaceEditingHandler.syncSurfaceDraftPreview(),
      syncSurfaceDraftFromWalls: (s) =>
          bundle.surfaceEditingHandler.syncSurfaceDraftFromWalls(s),
      syncWallArcDraft: () => bundle.wallDraftingHandler.syncWallArcDraft(),
      resolveInitialLevelId: (s, {int? preferred}) => bundle
          .viewStateCoordinator.policy
          .resolveInitialLevelId(s, preferred: preferred),
      defaultVisibleKindsForProjection: (s) =>
          bundle.viewStateCoordinator.defaultVisibleKindsForProjection(s),
      sanitizeVisibleKinds: ({required visibleKinds, required scene}) =>
          bundle.viewStateCoordinator.policy.sanitizeVisibleKinds(
        visibleKinds: visibleKinds,
        scene: scene,
      ),
      ensurePlanCoreVisibility: (k, s) =>
          bundle.viewStateCoordinator.policy.ensurePlanCoreVisibility(k, s),
      sceneForViewport: (s) =>
          bundle.viewStateCoordinator.policy.sceneForViewport(s),
      scheduleRecoveryAutosave: () =>
          bundle.projectStorageCoordinator.scheduleRecoveryAutosave(),
      mergeCustomizationsIntoScene: mergeCustomizationsIntoScene,
      notifyState: notifyState,
    );

    bundle.wallEditingHandler = WallEditingViewportHandler(
      uiController: uiController,
      sessionState: sessionState,
      draftSession: draftSession,
      openingTool: openingTool,
      surfaceTool: surfaceTool,
      trimTool: trimTool,
      viewportController: viewportController,
      authoringCommands: bundle.authoringCommands,
      isMounted: isMounted,
      getSnapDraftToGrid: snapDraftToGrid,
      isEngineBacked: engineBackedMode,
      getEngineRepository: engineRepository,
      draftCanConfirm: () => bundle.draftConfirmCoordinator.canConfirm,
      levelDraftEndpointsForElevation: (s, e) =>
          bundle.moveStartHandlers.levelDraftEndpointsForElevation(s, e),
      selectObject: (o) => bundle.authoringStateCoordinator.selectObject(o),
      primeOpeningDraftFromObject: (o) =>
          bundle.authoringStateCoordinator.primeOpeningDraftFromObject(o),
      snapDouble: (v, [step = 0.05]) =>
          bundle.surfaceEditingHandler.snapDouble(v, step),
      wallSnapIndexFor: ({int? excludeWallId}) =>
          bundle.surfaceEditingHandler.wallSnapIndexFor(
        excludeWallId: excludeWallId,
      ),
      snapPoint: (p) => bundle.surfaceEditingHandler.snapPoint(p),
      selectedObject: (s) => bundle.authoringStateCoordinator.selectedObject(s),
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
      syncOpeningDraft: () => bundle.surfaceEditingHandler.syncOpeningDraft(),
      findWallNearPlanPoint: (s, p, {double toleranceMeters = 0.45}) =>
          WorkspacePlanPickResolver.findWallNearPlanPoint(
        s,
        p,
        activeLevelId: sessionState.activeLevelId,
        toleranceMeters: toleranceMeters,
      ),
      applyEngineSceneResult: (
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
      clearDraft: () => bundle.authoringStateCoordinator.clearDraft(),
      resolvePlanPick: resolvePlanPick,
      beginSurfaceBoundarySegment: (p) =>
          bundle.surfaceEditingHandler.beginSurfaceBoundarySegment(p),
      commitSurfaceBoundarySegment: (p) =>
          bundle.surfaceEditingHandler.commitSurfaceBoundarySegment(p),
      confirmDraft: () => bundle.draftConfirmCoordinator.confirmDraft(),
      syncSurfaceDraftFromWalls: (s) =>
          bundle.surfaceEditingHandler.syncSurfaceDraftFromWalls(s),
      syncSurfaceDraftPreview: () =>
          bundle.surfaceEditingHandler.syncSurfaceDraftPreview(),
      handleBoundaryEditDragStart: (p) =>
          bundle.surfaceEditingHandler.handleBoundaryEditDragStart(p),
      handleBoundaryEditDragEnd: () =>
          bundle.surfaceEditingHandler.handleBoundaryEditDragEnd(),
      notifyState: notifyState,
    );

    bundle.surfaceEditingHandler = SurfaceEditingViewportHandler(
      uiController: uiController,
      sessionState: sessionState,
      draftSession: draftSession,
      wallTool: wallTool,
      openingTool: openingTool,
      surfaceTool: surfaceTool,
      viewportController: viewportController,
      authoringCommands: bundle.authoringCommands,
      isMounted: isMounted,
      getSnapDraftToGrid: snapDraftToGrid,
      getGridStepMeters: gridStepMeters,
      isEngineBacked: engineBackedMode,
      getEngineRepository: engineRepository,
      getWallSnapIndex: getWallSnapIndex,
      getWallSnapIndexScene: getWallSnapIndexScene,
      getWallSnapIndexLevelId: getWallSnapIndexLevelId,
      getWallSnapIndexExcludeWallId: getWallSnapIndexExcludeWallId,
      setWallSnapIndexCache: setWallSnapIndexCache,
      surfaceKindKey: () => bundle.wallEditingHandler.surfaceKindKey(),
      surfaceKindLabel: () => bundle.wallEditingHandler.surfaceKindLabel(),
      surfaceTargetKind: () => bundle.wallEditingHandler.surfaceTargetKind(),
      draftCanConfirm: () => bundle.draftConfirmCoordinator.canConfirm,
      findWallNearPlanPoint: (s, p, {double toleranceMeters = 0.45}) =>
          WorkspacePlanPickResolver.findWallNearPlanPoint(
        s,
        p,
        activeLevelId: sessionState.activeLevelId,
        toleranceMeters: toleranceMeters,
      ),
      selectedObject: (s) => bundle.authoringStateCoordinator.selectedObject(s),
      applyEngineSceneResult: (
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
      clearDraft: () => bundle.authoringStateCoordinator.clearDraft(),
      setInteractionMode: (m) =>
          bundle.authoringStateCoordinator.setInteractionMode(m),
      setProjectionMode: (m) =>
          bundle.viewCommandsController.setProjectionMode(m),
      selectLevel: (l) => bundle.authoringStateCoordinator.selectLevel(l),
      toggleBoundaryClosed: () =>
          bundle.authoringStateCoordinator.toggleBoundaryClosed(),
      confirmDraft: () => bundle.draftConfirmCoordinator.confirmDraft(),
      notifyState: notifyState,
    );
 }
