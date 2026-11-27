import 'package:flutter/material.dart';

import '../../../../core/application/concurrency/async_serial_queue.dart';
import '../../../../core/application/engine/viewer_project_session.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../plugins/architectural_style_renderer/architectural_style_plugin.dart';
import '../../../../plugins/object_pattern_style/object_pattern_style_plugin.dart';
import '../../../authoring/application/authoring_command_service.dart';
import '../../../authoring/presentation/tools/level_tool_controller.dart';
import '../../../authoring/presentation/tools/opening_tool_controller.dart';
import '../../../authoring/presentation/tools/surface_tool_controller.dart';
import '../../../authoring/presentation/tools/wall_tool_controller.dart';
import '../../../authoring/presentation/viewer_draft_session_controller.dart';
import '../../../documentation/presentation/sheet_workspace_controller.dart';
import '../../../projects/application/project_lifecycle_service.dart';
import '../../../projects/application/project_persistence_service.dart';
import '../../../projects/application/project_session_controller.dart';
import '../../../projects/infrastructure/project_recovery_store.dart';
import '../../../projects/presentation/project_lifecycle_coordinator.dart';
import '../../../projects/presentation/project_model_import_coordinator.dart';
import '../../../projects/presentation/project_samples_coordinator.dart';
import '../../../projects/presentation/project_staged_loading_coordinator.dart';
import '../../../projects/presentation/project_storage_coordinator.dart';
import '../../../projects/presentation/project_workspace_bridge.dart';
import '../../application/scene_view_service.dart';
import '../../application/workspace/view_workspace_store.dart';
import '../selection_controller.dart';
import '../viewport/render_scene_viewport_controller.dart';
import '../viewport/render_scene_viewport_types.dart';
import 'viewer_home_page.dart';
import 'viewer_workspace_ui_controller.dart';
import 'workspace_coordinator_bundle.dart';
import 'workspace_runtime_context.dart';
import 'workspace_session_state.dart';

class _WorkspaceProjectBridge implements ProjectWorkspaceBridge {
  const _WorkspaceProjectBridge(this._runtime, this._bundle);

  final WorkspaceRuntimeContext _runtime;
  final WorkspaceCoordinatorBundle _bundle;

  @override
  ViewerWorkspaceUiController get uiController => _runtime.uiController;
  @override
  WorkspaceSessionState get sessionState => _runtime.sessionState;
  @override
  ViewerDraftSessionController get draftSession => _runtime.draftSession;
  @override
  WallToolController get wallTool => _runtime.wallTool;
  @override
  LevelToolController get levelTool => _runtime.levelTool;
  @override
  OpeningToolController get openingTool => _runtime.openingTool;
  @override
  SurfaceToolController get surfaceTool => _runtime.surfaceTool;
  @override
  RenderSceneViewportController get viewportController =>
      _runtime.viewportController;
  @override
  SelectionController get selectionController => _runtime.selectionController;
  @override
  AuthoringCommandService get authoringCommands => _bundle.authoringCommands;
  @override
  ProjectPersistenceService get projectPersistence =>
      _runtime.projectPersistence;
  @override
  ProjectLifecycleService<ViewerEngineSession> get projectLifecycle =>
      _runtime.projectLifecycle;
  @override
  ProjectSessionController<ViewerEngineSession> get projectSession =>
      _runtime.projectSession;
  @override
  SceneViewService get sceneViews => _runtime.sceneViews;
  @override
  ViewWorkspaceStore get viewWorkspace => _runtime.viewWorkspace;
  @override
  SheetWorkspaceController get sheetWorkspace => _runtime.sheetWorkspace;
  @override
  ArchitecturalStyleController get styleController => _runtime.styleController;
  @override
  ObjectStyleRegistry get objectStyleRegistry => _runtime.objectStyleRegistry;
  @override
  ProjectRecoveryStore get recoveryStore => _runtime.recoveryStore;
  @override
  AsyncSerialQueue get sceneCommitQueue => _runtime.sceneCommitQueue;
  @override
  GlobalKey get projectPreviewBoundaryKey => _runtime.projectPreviewBoundaryKey;
  @override
  int get nativeFirstIfcThresholdBytes =>
      _runtime.nativeFirstIfcThresholdBytes;

  @override
  ViewerHomePage Function() get getWidget => _runtime.getWidget;
  @override
  BuildContext Function() get getContext => _runtime.getContext;
  @override
  bool Function() get isMounted => _runtime.isMounted;
  @override
  void Function(VoidCallback) get notifyState => _runtime.notifyState;
  @override
  bool get isEngineBacked => _runtime.engineBackedMode;
  @override
  ViewerEngineSession? get engineRepository => _runtime.engineRepository;

  @override
  RenderScene mergeCustomizationsIntoScene(RenderScene baseScene) =>
      _runtime.mergeCustomizationsIntoScene(baseScene);

  @override
  RenderSceneDisplayStyle defaultDisplayStyleForProjection() =>
      _bundle.viewStateCoordinator.policy.defaultDisplayStyle;

  @override
  int? resolveInitialLevelId(RenderScene scene, {int? preferred}) =>
      _bundle.viewStateCoordinator.policy
          .resolveInitialLevelId(scene, preferred: preferred);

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
  Future<void> activateSectionView(
    RenderSceneSection section,
    RenderSceneLoadResult result,
  ) =>
      _bundle.viewCommandsController.activateSectionView(section, result);

  @override
  void setDisplayStyle(RenderSceneDisplayStyle style) =>
      _bundle.viewCommandsController.setDisplayStyle(style);

  @override
  Future<void> setInteractionMode(RenderSceneInteractionMode mode) =>
      _bundle.authoringStateCoordinator.setInteractionMode(mode);

  @override
  Future<void> clearSelection() =>
      _bundle.authoringStateCoordinator.clearSelection();

  @override
  Future<void> cancelDraft() => _bundle.draftConfirmCoordinator.cancelDraft();

  @override
  void closeActiveSheet() => _bundle.projectViewsCoordinator.closeActiveSheet();

  @override
  Future<void> applyEngineSceneResult(
    RenderSceneLoadResult result, {
    required String message,
    int? revealElementId,
    int? selectElementId,
  }) =>
      _bundle.authoringStateCoordinator.applyEngineSceneResult(
        result,
        message: message,
        revealElementId: revealElementId,
        selectElementId: selectElementId,
      );
}

void assembleProjectCoordinators({
  required WorkspaceRuntimeContext runtime,
  required WorkspaceCoordinatorBundle bundle,
}) {
  final bridge = _WorkspaceProjectBridge(runtime, bundle);
  final hub = ProjectCoordinatorHub();

  hub.storage = ProjectStorageCoordinator(bridge: bridge, hub: hub);
  hub.lifecycle = ProjectLifecycleCoordinator(bridge: bridge, hub: hub);
  hub.modelImport = ProjectModelImportCoordinator(bridge: bridge, hub: hub);
  hub.samples = ProjectSamplesCoordinator(bridge: bridge, hub: hub);
  hub.stagedLoading =
      ProjectStagedLoadingCoordinator(bridge: bridge, hub: hub);

  bundle.projectStorageCoordinator = hub.storage;
  bundle.projectLifecycleCoordinator = hub.lifecycle;
  bundle.modelImportCoordinator = hub.modelImport;
  bundle.samplesCoordinator = hub.samples;
  bundle.stagedLoadingCoordinator = hub.stagedLoading;
}
