import '../../../authoring/application/authoring_command_service.dart';
import '../../../authoring/application/unified_scene_mutation_coordinator.dart';
import '../../../authoring/application/viewer_authoring_ports.dart';
import '../../../authoring/presentation/authoring_state_coordinator.dart';
import '../../../authoring/presentation/draft_confirm_coordinator.dart';
import '../../../authoring/presentation/levels/level_commands_controller.dart';
import '../../../authoring/presentation/tools/stair_and_room_viewport_handlers.dart';
import '../../../authoring/presentation/tools/surface_editing_viewport_handler.dart';
import '../../../authoring/presentation/tools/viewport_input_coordinator.dart';
import '../../../authoring/presentation/tools/viewport_move_start_handlers.dart';
import '../../../authoring/presentation/tools/wall_drafting_viewport_handler.dart';
import '../../../authoring/presentation/tools/wall_editing_viewport_handler.dart';
import '../../../families/application/family_authoring_gateway.dart';
import '../../../families/application/family_command_service.dart';
import '../../../projects/presentation/project_lifecycle_coordinator.dart';
import '../../../projects/presentation/project_model_import_coordinator.dart';
import '../../../projects/presentation/project_samples_coordinator.dart';
import '../../../projects/presentation/project_staged_loading_coordinator.dart';
import '../../../projects/presentation/project_storage_coordinator.dart';
import 'family_import_commands_controller.dart';
import 'project_views_coordinator.dart';
import 'view_commands_controller.dart';
import 'viewer_view_state_coordinator.dart';
import 'workspace_authoring_wiring.dart';
import 'workspace_layout_builder.dart';
import 'workspace_project_wiring.dart';
import 'workspace_runtime_context.dart';
import 'workspace_scene_interaction_coordinator.dart';
import 'workspace_section_controller.dart';
import 'workspace_side_panel_host.dart';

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

/// Assembles and cross-wires [WorkspaceCoordinatorBundle] using shared runtime
/// and feature bridge contracts instead of manual callback-wiring boilerplate.
class WorkspaceCoordinatorAssembler {
  const WorkspaceCoordinatorAssembler._();

  static WorkspaceCoordinatorBundle assemble({
    required WorkspaceRuntimeContext runtime,
  }) {
    final bundle = WorkspaceCoordinatorBundle();

    bundle.authoringCommands = AuthoringCommandService(
      ports: () {
        final session = runtime.engineRepository;
        if (!runtime.engineBackedMode || session == null) return null;
        return ViewerAuthoringPorts.fromSession(session);
      },
      creationGateway: () => runtime.engineRepository,
      engineEnabled: () => runtime.engineBackedMode,
    );

    bundle.mutationCoordinator = UnifiedSceneMutationCoordinator(
      isEngineBacked: () =>
          runtime.engineBackedMode && runtime.engineRepository != null,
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
        final session = runtime.engineRepository;
        if (session is FamilyAuthoringGateway) {
          return session as FamilyAuthoringGateway;
        }
        return null;
      },
      engineEnabled: () => runtime.engineBackedMode,
    );

    assembleAuthoringHandlers(runtime: runtime, bundle: bundle);
    assembleProjectCoordinators(runtime: runtime, bundle: bundle);

    bundle.viewCommandsController = ViewCommandsController(
      runtime: runtime,
      bundle: bundle,
    );
    bundle.projectViewsCoordinator = ProjectViewsCoordinator(
      runtime: runtime,
      bundle: bundle,
    );
    bundle.viewStateCoordinator = ViewerViewStateCoordinator(
      runtime: runtime,
      bundle: bundle,
    );
    bundle.familyImportCommands = FamilyImportCommandsController(
      runtime: runtime,
      bundle: bundle,
    );
    bundle.sidePanelBuilder = WorkspaceSidePanelBuilder(
      runtime: runtime,
      bundle: bundle,
    );
    bundle.sceneInteractionCoordinator = WorkspaceSceneInteractionCoordinator(
      runtime: runtime,
      bundle: bundle,
    );
    bundle.layoutBuilder = WorkspaceLayoutBuilder(
      runtime: runtime,
      bundle: bundle,
    );
    bundle.sectionController = WorkspaceSectionController(
      runtime: runtime,
      bundle: bundle,
    );

    return bundle;
  }
}
