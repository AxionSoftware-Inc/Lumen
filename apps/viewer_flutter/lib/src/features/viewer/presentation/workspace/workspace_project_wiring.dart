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

void assembleProjectCoordinators({
    required WorkspaceCoordinatorBundle bundle,
    required ViewerAppDependencies dependencies,
    required ProjectSessionController<ViewerEngineSession> projectSession,
    required ProjectLifecycleService<ViewerEngineSession> projectLifecycle,
    required ProjectPersistenceService projectPersistence,
    required SceneViewService sceneViews,
    required ViewerWorkspaceUiController uiController,
    required WorkspaceSessionState sessionState,
    required ViewerDraftSessionController draftSession,
    required RenderSceneViewportController viewportController,
    required SelectionController selectionController,
    required WallToolController wallTool,
    required LevelToolController levelTool,
    required OpeningToolController openingTool,
    required SurfaceToolController surfaceTool,
    required BimClipboardService clipboard,
    required ArchitecturalStyleController styleController,
    required ObjectStyleRegistry objectStyleRegistry,
    required SheetWorkspaceController sheetWorkspace,
    required ViewWorkspaceStore viewWorkspace,
    required ViewNavigationCoordinator viewNavigation,
    required AsyncSerialQueue sceneCommitQueue,
    required ProjectRecoveryStore recoveryStore,
    required GlobalKey projectPreviewBoundaryKey,
    required double defaultWallHeightMeters,
    required int nativeFirstIfcThresholdBytes,
    required BuildContext Function() getContext,
    required ViewerHomePage Function() getWidget,
    required bool Function() isMounted,
    required void Function(VoidCallback) notifyState,
    required ViewerEngineSession? Function() engineRepository,
    required bool Function() engineBackedMode,
    required bool Function() workspaceBusy,
    required Future<void> Function(Future<void> Function()) runViewNavigation,
    required Future<void> Function(Future<void> Function())
        runStrictViewNavigation,
    required RenderScene Function(RenderScene) mergeCustomizationsIntoScene,
  }) {
    bundle.viewCommandsController = ViewCommandsController(
      uiController: uiController,
      sessionState: sessionState,
      viewportController: viewportController,
      authoringCommands: bundle.authoringCommands,
      viewWorkspace: viewWorkspace,
      viewNavigation: viewNavigation,
      clipboard: clipboard,
      sceneViews: sceneViews,
      getContext: getContext,
      isMounted: isMounted,
      isEngineBacked: engineBackedMode,
      getEngineRepository: engineRepository,
      isWorkspaceBusy: workspaceBusy,
      getActiveViewTabId: () => viewWorkspace.activeTabId,
      runViewNavigation: runViewNavigation,
      openedViewTabById: viewWorkspace.tabById,
      sceneForViewport: (s) =>
          bundle.viewStateCoordinator.policy.sceneForViewport(s),
      defaultVisibleKindsForProjection: (s) =>
          bundle.viewStateCoordinator.defaultVisibleKindsForProjection(s),
      sanitizeVisibleKinds: ({required visibleKinds, required scene}) =>
          bundle.viewStateCoordinator.policy.sanitizeVisibleKinds(
        visibleKinds: visibleKinds,
        scene: scene,
      ),
      ensurePlanCoreVisibility: (k, s) =>
          bundle.viewStateCoordinator.policy.ensurePlanCoreVisibility(k, s),
      defaultDisplayStyleForProjection: () =>
          bundle.viewStateCoordinator.policy.defaultDisplayStyle,
      updateViewPresentation: (
        viewId, {
        orbitProjectionStyle,
        displayStyle,
      }) =>
          bundle.projectViewsCoordinator.updateViewPresentation(
        viewId,
        orbitProjectionStyle: orbitProjectionStyle,
        displayStyle: displayStyle,
      ),
      applyLoadResult: (
        result, {
        required String sourceLabel,
        bool resetProjectChanges = false,
        bool preserveViewport = false,
        bool nativeGeometryAlreadyLoaded = false,
        int? expectedSceneDataRevision,
      }) =>
          bundle.projectLifecycleCoordinator.applyLoadResult(
        result,
        sourceLabel: sourceLabel,
        resetProjectChanges: resetProjectChanges,
        preserveViewport: preserveViewport,
        nativeGeometryAlreadyLoaded: nativeGeometryAlreadyLoaded,
        expectedSceneDataRevision: expectedSceneDataRevision,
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
      notifyState: notifyState,
    );

    bundle.levelCommandsController = LevelCommandsController(
      uiController: uiController,
      sessionState: sessionState,
      authoringCommands: bundle.authoringCommands,
      mutationCoordinator: bundle.mutationCoordinator,
      clipboard: clipboard,
      getContext: getContext,
      isMounted: isMounted,
      isEngineBacked: engineBackedMode,
      getEngineRepository: engineRepository,
      activeLevel: (s) => bundle.viewStateCoordinator.policy.activeLevel(s),
      setActiveLevel: (id) => bundle.viewStateCoordinator.setActiveLevel(id),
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

    bundle.projectStorageCoordinator = ProjectStorageCoordinator(
      uiController: uiController,
      sessionState: sessionState,
      viewportController: viewportController,
      authoringCommands: bundle.authoringCommands,
      projectPersistence: projectPersistence,
      sceneViews: sceneViews,
      viewWorkspace: viewWorkspace,
      sheetWorkspace: sheetWorkspace,
      objectStyleRegistry: objectStyleRegistry,
      recoveryStore: recoveryStore,
      projectPreviewBoundaryKey: projectPreviewBoundaryKey,
      getContext: getContext,
      getWidget: getWidget,
      isMounted: isMounted,
      isEngineBacked: engineBackedMode,
      getEngineRepository: engineRepository,
      getSheetSourceScene: () => viewWorkspace.sheetSourceScene,
      getSheetViewScenes: () => viewWorkspace.sheetScenes,
      sceneForViewport: (s) =>
          bundle.viewStateCoordinator.policy.sceneForViewport(s),
      applyLoadResult: (
        result, {
        required String sourceLabel,
        bool resetProjectChanges = false,
        bool preserveViewport = false,
        bool nativeGeometryAlreadyLoaded = false,
        int? expectedSceneDataRevision,
      }) =>
          bundle.projectLifecycleCoordinator.applyLoadResult(
        result,
        sourceLabel: sourceLabel,
        resetProjectChanges: resetProjectChanges,
        preserveViewport: preserveViewport,
        nativeGeometryAlreadyLoaded: nativeGeometryAlreadyLoaded,
        expectedSceneDataRevision: expectedSceneDataRevision,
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
      notifyState: notifyState,
    );

    bundle.projectLifecycleCoordinator = ProjectLifecycleCoordinator(
      uiController: uiController,
      sessionState: sessionState,
      draftSession: draftSession,
      wallTool: wallTool,
      levelTool: levelTool,
      openingTool: openingTool,
      surfaceTool: surfaceTool,
      viewportController: viewportController,
      selectionController: selectionController,
      authoringCommands: bundle.authoringCommands,
      projectPersistence: projectPersistence,
      projectLifecycle: projectLifecycle,
      projectSession: projectSession,
      sceneViews: sceneViews,
      viewWorkspace: viewWorkspace,
      sheetWorkspace: sheetWorkspace,
      styleController: styleController,
      getWidget: getWidget,
      getSource: () => getWidget().source,
      isMounted: isMounted,
      isEngineBacked: engineBackedMode,
      getEngineRepository: engineRepository,
      loadIfc: (path, {required projectName}) =>
          bundle.modelImportCoordinator.loadModelPath(
        path,
        projectName: projectName,
      ),
      createTemplate: (t) => bundle.samplesCoordinator.createTemplate(t.name),
      loadBundledSample: () => bundle.samplesCoordinator.loadBundledSample(),
      openedViewTabById: viewWorkspace.tabById,
      activateSectionView: (s, r) =>
          bundle.viewCommandsController.activateSectionView(s, r),
      compileNativeBimCacheIfSupported: (s) =>
          bundle.stagedLoadingCoordinator.compileNativeBimCacheIfSupported(s),
      hydrateSecondaryScene: ({
        required session,
        required generation,
        required sourceLabel,
      }) =>
          bundle.stagedLoadingCoordinator.hydrateSecondaryScene(
        session: session,
        generation: generation,
        sourceLabel: sourceLabel,
      ),
      scheduleStagedProjectLoading: ({
        required session,
        required generation,
        required sourceLabel,
      }) =>
          bundle.stagedLoadingCoordinator.scheduleStagedProjectLoading(
        session: session,
        generation: generation,
        sourceLabel: sourceLabel,
      ),
      mergeCustomizationsIntoScene: mergeCustomizationsIntoScene,
      defaultDisplayStyleForProjection: () =>
          bundle.viewStateCoordinator.policy.defaultDisplayStyle,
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
      refreshHistoryState: () =>
          bundle.projectStorageCoordinator.refreshHistoryState(),
      setDisplayStyle: (s) => bundle.viewCommandsController.setDisplayStyle(s),
      setInteractionMode: (m) =>
          bundle.authoringStateCoordinator.setInteractionMode(m),
      clearSelection: () => bundle.authoringStateCoordinator.clearSelection(),
      cancelDraft: () => bundle.draftConfirmCoordinator.cancelDraft(),
      closeActiveSheet: () =>
          bundle.projectViewsCoordinator.closeActiveSheet(),
      notifyState: notifyState,
    );

    bundle.projectViewsCoordinator = ProjectViewsCoordinator(
      uiController: uiController,
      sessionState: sessionState,
      viewportController: viewportController,
      sceneViews: sceneViews,
      viewWorkspace: viewWorkspace,
      sheetWorkspace: sheetWorkspace,
      getContext: getContext,
      isMounted: isMounted,
      isEngineBacked: engineBackedMode,
      getEngineRepository: engineRepository,
      isWorkspaceBusy: workspaceBusy,
      runViewNavigation: runViewNavigation,
      runStrictViewNavigation: runStrictViewNavigation,
      setActiveLevelNow: (id, {targetProjectionMode}) =>
          bundle.viewStateCoordinator.setActiveLevelNow(
        id,
        targetProjectionMode: targetProjectionMode,
      ),
      setProjectionModeNow: bundle.viewCommandsController.setProjectionModeNow,
      activateSectionView: (s, r) =>
          bundle.viewCommandsController.activateSectionView(s, r),
      requestReturnToStart: () =>
          bundle.projectStorageCoordinator.requestReturnToStart(),
      notifyState: notifyState,
    );

    bundle.modelImportCoordinator = ProjectModelImportCoordinator(
      uiController: uiController,
      sessionState: sessionState,
      projectLifecycle: projectLifecycle,
      projectSession: projectSession,
      viewportController: viewportController,
      viewWorkspace: viewWorkspace,
      nativeFirstIfcThresholdBytes: nativeFirstIfcThresholdBytes,
      isMounted: isMounted,
      getEngineRepository: engineRepository,
      nextLoadGeneration: () => ++sessionState.sceneLoadGeneration,
      getLoadGeneration: () => sessionState.sceneLoadGeneration,
      sceneForViewport: (s) =>
          bundle.viewStateCoordinator.policy.sceneForViewport(s),
      writeRecoveryAutosave: ({bool ignoreBusy = false}) =>
          bundle.projectStorageCoordinator.writeRecoveryAutosave(
        ignoreBusy: ignoreBusy,
      ),
      applyLoadResult: (
        result, {
        required String sourceLabel,
        bool resetProjectChanges = false,
        bool preserveViewport = false,
        bool nativeGeometryAlreadyLoaded = false,
        int? expectedSceneDataRevision,
      }) =>
          bundle.projectLifecycleCoordinator.applyLoadResult(
        result,
        sourceLabel: sourceLabel,
        resetProjectChanges: resetProjectChanges,
        preserveViewport: preserveViewport,
        nativeGeometryAlreadyLoaded: nativeGeometryAlreadyLoaded,
        expectedSceneDataRevision: expectedSceneDataRevision,
      ),
      scheduleStagedProjectLoading: ({
        required session,
        required generation,
        required sourceLabel,
      }) =>
          bundle.stagedLoadingCoordinator.scheduleStagedProjectLoading(
        session: session,
        generation: generation,
        sourceLabel: sourceLabel,
      ),
      hydrateSecondaryScene: ({
        required session,
        required generation,
        required sourceLabel,
      }) =>
          bundle.stagedLoadingCoordinator.hydrateSecondaryScene(
        session: session,
        generation: generation,
        sourceLabel: sourceLabel,
      ),
      notifyState: notifyState,
    );

    bundle.samplesCoordinator = ProjectSamplesCoordinator(
      uiController: uiController,
      sessionState: sessionState,
      projectLifecycle: projectLifecycle,
      projectPersistence: projectPersistence,
      projectSession: projectSession,
      sceneViews: sceneViews,
      viewportController: viewportController,
      source: getWidget().source,
      preferEngineBackedBundledSample:
          getWidget().preferEngineBackedBundledSample,
      isMounted: isMounted,
      setProjectUnitSettings: (ProjectUnitSettings u) =>
          sessionState.units = u,
      getEngineRepository: engineRepository,
      isEngineBacked: engineBackedMode,
      nextLoadGeneration: () => ++sessionState.sceneLoadGeneration,
      getLoadGeneration: () => sessionState.sceneLoadGeneration,
      compileNativeBimCacheIfSupported: (s) =>
          bundle.stagedLoadingCoordinator.compileNativeBimCacheIfSupported(s),
      applyLoadResult: (
        result, {
        required String sourceLabel,
        bool resetProjectChanges = false,
        bool preserveViewport = false,
        bool nativeGeometryAlreadyLoaded = false,
        int? expectedSceneDataRevision,
      }) =>
          bundle.projectLifecycleCoordinator.applyLoadResult(
        result,
        sourceLabel: sourceLabel,
        resetProjectChanges: resetProjectChanges,
        preserveViewport: preserveViewport,
        nativeGeometryAlreadyLoaded: nativeGeometryAlreadyLoaded,
        expectedSceneDataRevision: expectedSceneDataRevision,
      ),
      scheduleStagedProjectLoading: ({
        required session,
        required generation,
        required sourceLabel,
      }) =>
          bundle.stagedLoadingCoordinator.scheduleStagedProjectLoading(
        session: session,
        generation: generation,
        sourceLabel: sourceLabel,
      ),
      hydrateSecondaryScene: ({
        required session,
        required generation,
        required sourceLabel,
      }) =>
          bundle.stagedLoadingCoordinator.hydrateSecondaryScene(
        session: session,
        generation: generation,
        sourceLabel: sourceLabel,
      ),
      notifyState: notifyState,
    );

    bundle.stagedLoadingCoordinator = ProjectStagedLoadingCoordinator(
      uiController: uiController,
      sessionState: sessionState,
      projectSession: projectSession,
      sceneViews: sceneViews,
      viewportController: viewportController,
      sceneCommitQueue: sceneCommitQueue,
      isMounted: isMounted,
      getSceneDataRevision: () => sessionState.sceneDataRevision,
      getLoadGeneration: () => sessionState.sceneLoadGeneration,
      isEngineBacked: engineBackedMode,
      usesProjectionDefaultVisibility: () =>
          sessionState.usesProjectionDefaultVisibility,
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
      applyLoadResult: (
        result, {
        required String sourceLabel,
        bool resetProjectChanges = false,
        bool preserveViewport = false,
        bool nativeGeometryAlreadyLoaded = false,
        int? expectedSceneDataRevision,
      }) =>
          bundle.projectLifecycleCoordinator.applyLoadResult(
        result,
        sourceLabel: sourceLabel,
        resetProjectChanges: resetProjectChanges,
        preserveViewport: preserveViewport,
        nativeGeometryAlreadyLoaded: nativeGeometryAlreadyLoaded,
        expectedSceneDataRevision: expectedSceneDataRevision,
      ),
      notifyState: notifyState,
    );

    bundle.viewStateCoordinator = ViewerViewStateCoordinator(
      uiController: uiController,
      sessionState: sessionState,
      viewportController: viewportController,
      authoringCommands: bundle.authoringCommands,
      mutationCoordinator: bundle.mutationCoordinator,
      sceneViews: sceneViews,
      defaultWallHeightMeters: defaultWallHeightMeters,
      isMounted: isMounted,
      getEngineRepository: engineRepository,
      isEngineBacked: engineBackedMode,
      setProjectionModeState: (m) => sessionState.projectionMode = m,
      setDisplayStyleState: (s) => sessionState.displayStyle = s,
      usesProjectionDefaultVisibility: () =>
          sessionState.usesProjectionDefaultVisibility,
      usesProjectionDefaultDisplayStyle: () =>
          sessionState.usesProjectionDefaultDisplayStyle,
      stagedProjectLoading: () => sessionState.stagedProjectLoading,
      interiorDetailsLoaded: () => sessionState.interiorDetailsLoaded,
      filterLargeProjectKinds: LargeProjectLoadPolicy.initialKinds,
      setDraftFloorTopElevationMeters: (v) => surfaceTool.floorTopMeters = v,
      setDraftSurfaceHeightMeters: (v) => surfaceTool.heightMeters = v,
      mergeCustomizationsIntoScene: mergeCustomizationsIntoScene,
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
      runViewNavigation: runViewNavigation,
      notifyState: notifyState,
    );

    bundle.familyImportCommands = FamilyImportCommandsController(
      uiController: uiController,
      sessionState: sessionState,
      getEngineRepository: engineRepository,
      isEngineBacked: engineBackedMode,
      selectedObject: (s) => bundle.authoringStateCoordinator.selectedObject(s),
      importIfc: () => bundle.modelImportCoordinator.importModelFile(),
      loadIfcPath: (path, {required projectName}) =>
          bundle.modelImportCoordinator.loadModelPath(
        path,
        projectName: projectName,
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
      notifyState: notifyState,
    );
 }
