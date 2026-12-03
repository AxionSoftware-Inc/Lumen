import 'package:flutter/material.dart';

import '../../../../core/application/concurrency/async_serial_queue.dart';
import '../../../../core/application/engine/viewer_project_session.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../authoring/application/authoring_command_service.dart';
import '../../../authoring/application/geometry/wall_authoring_geometry.dart';
import '../../../authoring/application/unified_scene_mutation_coordinator.dart';
import '../../../authoring/presentation/authoring_state_coordinator.dart';
import '../../../authoring/presentation/authoring_workspace_bridge.dart';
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
import '../../application/workspace/view_workspace_store.dart';
import '../selection_controller.dart';
import '../viewport/render_scene_viewport_controller.dart';
import '../viewport/render_scene_viewport_types.dart';
import 'viewer_workspace_ui_controller.dart';
import 'workspace_coordinator_bundle.dart';
import 'workspace_plan_pick_resolver.dart';
import 'workspace_runtime_context.dart';
import 'workspace_session_state.dart';

class _WorkspaceAuthoringBridge implements AuthoringWorkspaceBridge {
  const _WorkspaceAuthoringBridge(this._runtime, this._bundle);

  final WorkspaceRuntimeContext _runtime;
  final WorkspaceCoordinatorBundle _bundle;

  @override ViewerWorkspaceUiController get uiController => _runtime.uiController;
  @override WorkspaceSessionState get sessionState => _runtime.sessionState;
  @override ViewerDraftSessionController get draftSession => _runtime.draftSession;
  @override WallToolController get wallTool => _runtime.wallTool;
  @override LevelToolController get levelTool => _runtime.levelTool;
  @override OpeningToolController get openingTool => _runtime.openingTool;
  @override SurfaceToolController get surfaceTool => _runtime.surfaceTool;
  @override StairToolController get stairTool => _runtime.stairTool;
  @override TrimExtendToolController get trimTool => _runtime.trimTool;
  @override BimClipboardService get clipboard => _runtime.clipboard;
  @override RenderSceneViewportController get viewportController => _runtime.viewportController;
  @override SelectionController get selectionController => _runtime.selectionController;
  @override ViewWorkspaceStore get viewWorkspace => _runtime.viewWorkspace;
  @override AsyncSerialQueue get sceneCommitQueue => _runtime.sceneCommitQueue;
  @override AuthoringCommandService get authoringCommands => _bundle.authoringCommands;
  @override UnifiedSceneMutationCoordinator get mutationCoordinator => _bundle.mutationCoordinator;
  @override double get defaultWallThicknessMeters => _runtime.defaultWallThicknessMeters;
  @override double get defaultWallHeightMeters => _runtime.defaultWallHeightMeters;
  @override BuildContext Function() get getContext => _runtime.getContext;
  @override bool Function() get isMounted => _runtime.isMounted;
  @override void Function(VoidCallback) get notifyState => _runtime.notifyState;
  @override void Function(String) get traceAndroidMutation => _runtime.traceAndroidMutation;
  @override bool get isEngineBacked => _runtime.engineBackedMode;
  @override ViewerEngineSession? get engineRepository => _runtime.engineRepository;
  @override bool get snapDraftToGrid => _runtime.snapDraftToGrid;
  @override double get gridStepMeters => _runtime.gridStepMeters;
  @override WallSnapIndex? get wallSnapIndex => _runtime.wallSnapIndex;
  @override RenderScene? get wallSnapIndexScene => _runtime.wallSnapIndexScene;
  @override int? get wallSnapIndexLevelId => _runtime.wallSnapIndexLevelId;
  @override int? get wallSnapIndexExcludeWallId => _runtime.wallSnapIndexExcludeWallId;

  @override
  void setWallSnapIndexCache(
    WallSnapIndex? index,
    RenderScene? scene,
    int? levelId,
    int? excludeWallId,
  ) =>
      _runtime.setWallSnapIndexCache(index, scene, levelId, excludeWallId);

  @override
  RenderSceneLevel? activeLevel(RenderScene scene) =>
      _bundle.viewStateCoordinator.policy.activeLevel(scene);

  @override
  double activeLevelElevation(RenderScene scene) =>
      _bundle.viewStateCoordinator.policy.activeLevelElevation(scene);

  @override
  double activeLevelDefaultWallHeight(RenderScene scene) =>
      _bundle.viewStateCoordinator.policy.activeLevelDefaultWallHeight(
        scene,
        fallbackMeters: _runtime.defaultWallHeightMeters,
      );

  @override
  RenderSceneLevel? nextHigherLevel(RenderScene scene, int baseLevelId) =>
      _bundle.viewStateCoordinator.policy.nextHigherLevel(scene, baseLevelId);

  @override
  RenderSceneLevel? pickLevelAtElevation(
    RenderScene scene,
    RenderScenePoint? modelPoint, {
    double toleranceMeters = 1.4,
  }) =>
      _bundle.viewStateCoordinator.policy.pickLevelAtElevation(
        scene,
        modelPoint,
        toleranceMeters: toleranceMeters,
      );

  @override
  int? resolveInitialLevelId(RenderScene scene, {int? preferred}) =>
      _bundle.viewStateCoordinator.policy
          .resolveInitialLevelId(scene, preferred: preferred);

  @override
  Future<void> setActiveLevel(int? levelId) =>
      _bundle.viewStateCoordinator.setActiveLevel(levelId);

  @override
  Future<void> setProjectionMode(RenderSceneProjectionMode mode) =>
      _bundle.viewCommandsController.setProjectionMode(mode);

  @override
  Future<void> openElevationViewTab(RenderSceneProjectionMode mode) =>
      _bundle.projectViewsCoordinator.openElevationViewTab(mode);

  @override
  Future<void> openSectionViewTab(RenderSceneSection section) =>
      _bundle.projectViewsCoordinator.openSectionViewTab(section);

  @override
  Set<String> defaultVisibleKindsForProjection(RenderScene scene) =>
      _bundle.viewStateCoordinator.defaultVisibleKindsForProjection(scene);

  @override
  Set<String> sanitizeVisibleKinds({
    required RenderScene scene,
    required Set<String> visibleKinds,
  }) =>
      _bundle.viewStateCoordinator.policy.sanitizeVisibleKinds(
        visibleKinds: visibleKinds,
        scene: scene,
      );

  @override
  Set<String> ensurePlanCoreVisibility(Set<String> kinds, RenderScene scene) =>
      _bundle.viewStateCoordinator.policy
          .ensurePlanCoreVisibility(kinds, scene);

  @override
  RenderScene sceneForViewport(RenderScene scene) =>
      _bundle.viewStateCoordinator.policy.sceneForViewport(scene);

  @override
  RenderScene mergeCustomizationsIntoScene(RenderScene baseScene) =>
      _runtime.mergeCustomizationsIntoScene(baseScene);

  @override
  RenderSceneObject? resolvePlanPick(
    RenderScenePoint point,
    Set<String> allowedKinds,
    double toleranceMeters,
  ) =>
      _runtime.resolvePlanPick(point, allowedKinds, toleranceMeters);

  @override
  RenderSceneObject? findWallNearPlanPoint(
    RenderScene scene,
    RenderScenePoint point, {
    double toleranceMeters = 0.45,
  }) =>
      WorkspacePlanPickResolver.findWallNearPlanPoint(
        scene,
        point,
        activeLevelId: _runtime.sessionState.activeLevelId,
        toleranceMeters: toleranceMeters,
      );

  @override
  Future<void> handleAddSectionTap(RenderScenePoint? modelPoint) =>
      _bundle.sectionController.handleAddSectionTap(modelPoint);

  @override
  Future<void> handleAddColumnTap(RenderScenePoint? modelPoint) =>
      _bundle.sceneInteractionCoordinator.handleAddColumnTap(modelPoint);

  @override
  Future<void> handleAddBeamTap(RenderScenePoint? modelPoint) =>
      _bundle.sceneInteractionCoordinator.handleAddBeamTap(modelPoint);

  @override
  void handleAddBeamHover(RenderSceneTapDetails details) =>
      _bundle.sceneInteractionCoordinator.handleAddBeamHover(details);

  @override
  void updateSectionDraftPreview(RenderScenePoint start, RenderScenePoint end) =>
      _bundle.sectionController.updateSectionDraftPreview(start, end);

  @override
  Future<void> commitSectionDraft(
    RenderScenePoint start,
    RenderScenePoint end, {
    BuildContext? context,
  }) =>
      _bundle.sectionController.commitSectionDraft(start, end, context: context);

  @override
  void scheduleRecoveryAutosave() =>
      _bundle.projectStorageCoordinator.scheduleRecoveryAutosave();
}

void assembleAuthoringHandlers({
  required WorkspaceRuntimeContext runtime,
  required WorkspaceCoordinatorBundle bundle,
}) {
  final bridge = _WorkspaceAuthoringBridge(runtime, bundle);
  final hub = AuthoringCoordinatorHub();

  hub.stair = StairViewportHandler(bridge: bridge, hub: hub);
  hub.room = RoomViewportHandler(bridge: bridge, hub: hub);
  hub.wallDrafting = WallDraftingViewportHandler(bridge: bridge, hub: hub);
  hub.moveStart = ViewportMoveStartHandlers(bridge: bridge, hub: hub);
  hub.draftConfirm = DraftConfirmCoordinator(bridge: bridge, hub: hub);
  hub.input = ViewportInputCoordinator(bridge: bridge, hub: hub);
  hub.state = AuthoringStateCoordinator(bridge: bridge, hub: hub);
  hub.wallEditing = WallEditingViewportHandler(bridge: bridge, hub: hub);
  hub.surfaceEditing = SurfaceEditingViewportHandler(bridge: bridge, hub: hub);
  hub.levels = LevelCommandsController(bridge: bridge, hub: hub);

  bundle.stairHandler = hub.stair;
  bundle.roomHandler = hub.room;
  bundle.wallDraftingHandler = hub.wallDrafting;
  bundle.moveStartHandlers = hub.moveStart;
  bundle.draftConfirmCoordinator = hub.draftConfirm;
  bundle.inputCoordinator = hub.input;
  bundle.authoringStateCoordinator = hub.state;
  bundle.wallEditingHandler = hub.wallEditing;
  bundle.surfaceEditingHandler = hub.surfaceEditing;
  bundle.levelCommandsController = hub.levels;
}
