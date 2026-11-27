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
import 'workspace_session_state.dart';
import 'workspace_authoring_wiring.dart';
import 'workspace_project_wiring.dart';
import 'workspace_side_panel_host.dart';
import 'workspace_ui_wiring.dart';

/// Holds all workspace coordinators and viewport tool handlers assembled for a
/// live [ViewerHomePage] state.
class WorkspaceCoordinatorBundle {
  late final AuthoringCommandService authoringCommands;
  late final UnifiedSceneMutationCoordinator mutationCoordinator;
  late final FamilyCommandService familyCommands;
  late final StairViewportHandler stairHandler;
  late final RoomViewportHandler roomHandler;
  late final WallDraftingViewportHandler wallDraftingHandler;
  late final WallEditingViewportHandler wallEditingHandler;
  late final SurfaceEditingViewportHandler surfaceEditingHandler;
  late final ViewportMoveStartHandlers moveStartHandlers;
  late final DraftConfirmCoordinator draftConfirmCoordinator;
  late final ViewportInputCoordinator inputCoordinator;
  late final AuthoringStateCoordinator authoringStateCoordinator;
  late final ViewCommandsController viewCommandsController;
  late final LevelCommandsController levelCommandsController;
  late final ProjectStorageCoordinator projectStorageCoordinator;
  late final ProjectLifecycleCoordinator projectLifecycleCoordinator;
  late final ProjectViewsCoordinator projectViewsCoordinator;
  late final WorkspaceSidePanelBuilder sidePanelBuilder;
  late final WorkspaceSceneInteractionCoordinator sceneInteractionCoordinator;
  late final WorkspaceLayoutBuilder layoutBuilder;
  late final WorkspaceSectionController sectionController;
  late final ProjectModelImportCoordinator modelImportCoordinator;
  late final ProjectSamplesCoordinator samplesCoordinator;
  late final ProjectStagedLoadingCoordinator stagedLoadingCoordinator;
  late final ViewerViewStateCoordinator viewStateCoordinator;
  late final FamilyImportCommandsController familyImportCommands;
}

/// Assembles and cross-wires [WorkspaceCoordinatorBundle] in focused groups,
/// keeping [ViewerHomePage] state focused on Flutter lifecycle and rendering.
class WorkspaceCoordinatorAssembler {
  const WorkspaceCoordinatorAssembler._();

  static WorkspaceCoordinatorBundle assemble({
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
    required InspectorController inspectorController,
    required WallToolController wallTool,
    required LevelToolController levelTool,
    required OpeningToolController openingTool,
    required SurfaceToolController surfaceTool,
    required StairToolController stairTool,
    required TrimExtendToolController trimTool,
    required BimClipboardService clipboard,
    required ArchitecturalStyleController styleController,
    required ObjectStyleRegistry objectStyleRegistry,
    required SheetWorkspaceController sheetWorkspace,
    required ViewWorkspaceStore viewWorkspace,
    required ViewNavigationCoordinator viewNavigation,
    required AsyncSerialQueue sceneCommitQueue,
    required ProjectRecoveryStore recoveryStore,
    required GlobalKey projectPreviewBoundaryKey,
    required double defaultWallThicknessMeters,
    required double defaultWallHeightMeters,
    required int nativeFirstIfcThresholdBytes,
    required BuildContext Function() getContext,
    required ViewerHomePage Function() getWidget,
    required bool Function() isMounted,
    required void Function(VoidCallback) notifyState,
    required void Function(String) traceAndroidMutation,
    required RenderSceneObject? Function(
      RenderScenePoint,
      Set<String>,
      double,
    ) resolvePlanPick,
    required RenderScene Function(RenderScene) mergeCustomizationsIntoScene,
    required Future<void> Function(Future<void> Function()) runViewNavigation,
    required Future<void> Function(Future<void> Function())
        runStrictViewNavigation,
    required void Function(ViewerAppSettings) applySettingsToWorkspace,
    required WallSnapIndex? Function() getWallSnapIndex,
    required RenderScene? Function() getWallSnapIndexScene,
    required int? Function() getWallSnapIndexLevelId,
    required int? Function() getWallSnapIndexExcludeWallId,
    required void Function(WallSnapIndex?, RenderScene?, int?, int?)
        setWallSnapIndexCache,
  }) {
    final bundle = WorkspaceCoordinatorBundle();

    ViewerEngineSession? engineRepository() => projectSession.session;
    bool engineBackedMode() => projectSession.isEngineBacked;
    bool workspaceBusy() =>
        uiController.isBusy || uiController.isViewNavigationBusy;
    bool snapDraftToGrid() =>
        sessionState.settings.snappingEnabled && sessionState.settings.gridSnap;
    double gridStepMeters() => sessionState.settings.gridSpacing;
    bool isSurfaceAuthoring() =>
        draftSession.interactionMode == RenderSceneInteractionMode.addFloor ||
        draftSession.interactionMode == RenderSceneInteractionMode.addCeiling ||
        draftSession.interactionMode == RenderSceneInteractionMode.addRoof;

    Set<String> authoringPickKinds() => switch (draftSession.interactionMode) {
          RenderSceneInteractionMode.addDoor ||
          RenderSceneInteractionMode.addWindow ||
          RenderSceneInteractionMode.trimExtend =>
            const <String>{'wall'},
          RenderSceneInteractionMode.addFloor ||
          RenderSceneInteractionMode.addCeiling ||
          RenderSceneInteractionMode.addRoof =>
            switch (surfaceTool.drawMode) {
              RenderSceneSurfaceDrawMode.pickWalls => const <String>{'wall'},
              RenderSceneSurfaceDrawMode.autoRoom => const <String>{},
              _ => const <String>{},
            },
          RenderSceneInteractionMode.addRoom => const <String>{},
          _ => const <String>{},
        };

    bundle.authoringCommands = AuthoringCommandService(
      ports: () {
        final session = engineRepository();
        if (!engineBackedMode() || session == null) return null;
        return ViewerAuthoringPorts.fromSession(session);
      },
      creationGateway: engineRepository,
      engineEnabled: engineBackedMode,
    );

    bundle.mutationCoordinator = UnifiedSceneMutationCoordinator(
      isEngineBacked: () => engineBackedMode() && engineRepository() != null,
      commands: bundle.authoringCommands,
      applyEngineResult: (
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
      applyFallbackScene: (
        scene, {
        required String message,
        bool authoritative = false,
        int? revealElementId,
        int? selectElementId,
      }) =>
          bundle.authoringStateCoordinator.applySceneChange(
        scene,
        message: message,
        authoritative: authoritative,
        revealElementId: revealElementId,
        selectElementId: selectElementId,
      ),
    );

    bundle.familyCommands = FamilyCommandService(
      gateway: () {
        final session = engineRepository();
        if (session is FamilyAuthoringGateway) {
          return session as FamilyAuthoringGateway;
        }
        return null;
      },
      engineEnabled: engineBackedMode,
    );

    assembleAuthoringHandlers(
      bundle: bundle,
      uiController: uiController,
      sessionState: sessionState,
      draftSession: draftSession,
      viewportController: viewportController,
      selectionController: selectionController,
      wallTool: wallTool,
      levelTool: levelTool,
      openingTool: openingTool,
      surfaceTool: surfaceTool,
      stairTool: stairTool,
      trimTool: trimTool,
      viewWorkspace: viewWorkspace,
      sceneCommitQueue: sceneCommitQueue,
      defaultWallThicknessMeters: defaultWallThicknessMeters,
      defaultWallHeightMeters: defaultWallHeightMeters,
      getContext: getContext,
      isMounted: isMounted,
      notifyState: notifyState,
      engineRepository: engineRepository,
      engineBackedMode: engineBackedMode,
      snapDraftToGrid: snapDraftToGrid,
      gridStepMeters: gridStepMeters,
      traceAndroidMutation: traceAndroidMutation,
      resolvePlanPick: resolvePlanPick,
      mergeCustomizationsIntoScene: mergeCustomizationsIntoScene,
      getWallSnapIndex: getWallSnapIndex,
      getWallSnapIndexScene: getWallSnapIndexScene,
      getWallSnapIndexLevelId: getWallSnapIndexLevelId,
      getWallSnapIndexExcludeWallId: getWallSnapIndexExcludeWallId,
      setWallSnapIndexCache: setWallSnapIndexCache,
    );

    assembleProjectCoordinators(
      bundle: bundle,
      dependencies: dependencies,
      projectSession: projectSession,
      projectLifecycle: projectLifecycle,
      projectPersistence: projectPersistence,
      sceneViews: sceneViews,
      uiController: uiController,
      sessionState: sessionState,
      draftSession: draftSession,
      viewportController: viewportController,
      selectionController: selectionController,
      wallTool: wallTool,
      levelTool: levelTool,
      openingTool: openingTool,
      surfaceTool: surfaceTool,
      clipboard: clipboard,
      styleController: styleController,
      objectStyleRegistry: objectStyleRegistry,
      sheetWorkspace: sheetWorkspace,
      viewWorkspace: viewWorkspace,
      viewNavigation: viewNavigation,
      sceneCommitQueue: sceneCommitQueue,
      recoveryStore: recoveryStore,
      projectPreviewBoundaryKey: projectPreviewBoundaryKey,
      defaultWallHeightMeters: defaultWallHeightMeters,
      nativeFirstIfcThresholdBytes: nativeFirstIfcThresholdBytes,
      getContext: getContext,
      getWidget: getWidget,
      isMounted: isMounted,
      notifyState: notifyState,
      engineRepository: engineRepository,
      engineBackedMode: engineBackedMode,
      workspaceBusy: workspaceBusy,
      runViewNavigation: runViewNavigation,
      runStrictViewNavigation: runStrictViewNavigation,
      mergeCustomizationsIntoScene: mergeCustomizationsIntoScene,
    );

    assembleUiCoordinators(
      bundle: bundle,
      dependencies: dependencies,
      projectPersistence: projectPersistence,
      uiController: uiController,
      sessionState: sessionState,
      draftSession: draftSession,
      viewportController: viewportController,
      inspectorController: inspectorController,
      wallTool: wallTool,
      levelTool: levelTool,
      openingTool: openingTool,
      surfaceTool: surfaceTool,
      stairTool: stairTool,
      trimTool: trimTool,
      styleController: styleController,
      objectStyleRegistry: objectStyleRegistry,
      sheetWorkspace: sheetWorkspace,
      viewWorkspace: viewWorkspace,
      projectPreviewBoundaryKey: projectPreviewBoundaryKey,
      getContext: getContext,
      getWidget: getWidget,
      isMounted: isMounted,
      notifyState: notifyState,
      engineBackedMode: engineBackedMode,
      workspaceBusy: workspaceBusy,
      snapDraftToGrid: snapDraftToGrid,
      isSurfaceAuthoring: isSurfaceAuthoring,
      authoringPickKinds: authoringPickKinds,
      resolvePlanPick: resolvePlanPick,
      applySettingsToWorkspace: applySettingsToWorkspace,
    );

    return bundle;
  }

}
