import 'package:flutter/material.dart';

import '../../../core/application/concurrency/async_serial_queue.dart';
import '../../../core/application/engine/viewer_project_session.dart';
import '../../../core/application/render_scene/render_scene_models.dart';
import '../../../plugins/architectural_style_renderer/architectural_style_plugin.dart';
import '../../../plugins/object_pattern_style/object_pattern_style_plugin.dart';
import '../../authoring/application/authoring_command_service.dart';
import '../../authoring/presentation/tools/level_tool_controller.dart';
import '../../authoring/presentation/tools/opening_tool_controller.dart';
import '../../authoring/presentation/tools/surface_tool_controller.dart';
import '../../authoring/presentation/tools/wall_tool_controller.dart';
import '../../authoring/presentation/viewer_draft_session_controller.dart';
import '../../documentation/presentation/sheet_workspace_controller.dart';
import '../../viewer/application/scene_view_service.dart';
import '../../viewer/application/workspace/view_workspace_store.dart';
import '../../viewer/presentation/selection_controller.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../viewer/presentation/workspace/viewer_home_page.dart';
import '../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../viewer/presentation/workspace/workspace_session_state.dart';
import '../application/project_lifecycle_service.dart';
import '../application/project_persistence_service.dart';
import '../application/project_session_controller.dart';
import '../infrastructure/project_recovery_store.dart';
import 'project_lifecycle_coordinator.dart';
import 'project_model_import_coordinator.dart';
import 'project_samples_coordinator.dart';
import 'project_staged_loading_coordinator.dart';
import 'project_storage_coordinator.dart';

/// Groups the five project coordinators so they can collaborate without
/// forwarding dozens of peer lambdas across constructors.
class ProjectCoordinatorHub {
  late ProjectLifecycleCoordinator lifecycle;
  late ProjectStorageCoordinator storage;
  late ProjectModelImportCoordinator modelImport;
  late ProjectSamplesCoordinator samples;
  late ProjectStagedLoadingCoordinator stagedLoading;
}

/// Workspace contract consumed by `features/projects/presentation/` without
/// importing workspace bundle internals.
abstract interface class ProjectWorkspaceBridge {
  ViewerWorkspaceUiController get uiController;
  WorkspaceSessionState get sessionState;
  ViewerDraftSessionController get draftSession;
  WallToolController get wallTool;
  LevelToolController get levelTool;
  OpeningToolController get openingTool;
  SurfaceToolController get surfaceTool;
  RenderSceneViewportController get viewportController;
  SelectionController get selectionController;
  AuthoringCommandService get authoringCommands;
  ProjectPersistenceService get projectPersistence;
  ProjectLifecycleService<ViewerEngineSession> get projectLifecycle;
  ProjectSessionController<ViewerEngineSession> get projectSession;
  SceneViewService get sceneViews;
  ViewWorkspaceStore get viewWorkspace;
  SheetWorkspaceController get sheetWorkspace;
  ArchitecturalStyleController get styleController;
  ObjectStyleRegistry get objectStyleRegistry;
  ProjectRecoveryStore get recoveryStore;
  AsyncSerialQueue get sceneCommitQueue;
  GlobalKey get projectPreviewBoundaryKey;
  int get nativeFirstIfcThresholdBytes;

  ViewerHomePage Function() get getWidget;
  BuildContext Function() get getContext;
  bool Function() get isMounted;
  void Function(VoidCallback) get notifyState;
  bool get isEngineBacked;
  ViewerEngineSession? get engineRepository;

  RenderScene mergeCustomizationsIntoScene(RenderScene baseScene);
  RenderSceneDisplayStyle defaultDisplayStyleForProjection();
  int? resolveInitialLevelId(RenderScene scene, {int? preferred});
  Set<String> defaultVisibleKindsForProjection(RenderScene scene);
  Set<String> sanitizeVisibleKinds({
    required RenderScene scene,
    required Set<String> visibleKinds,
  });
  Set<String> ensurePlanCoreVisibility(Set<String> kinds, RenderScene scene);
  RenderScene sceneForViewport(RenderScene scene);

  Future<void> activateSectionView(
    RenderSceneSection section,
    RenderSceneLoadResult result,
  );
  void setDisplayStyle(RenderSceneDisplayStyle style);
  Future<void> setInteractionMode(RenderSceneInteractionMode mode);
  Future<void> clearSelection();
  Future<void> cancelDraft();
  void closeActiveSheet();
  Future<void> applyEngineSceneResult(
    RenderSceneLoadResult result, {
    required String message,
    int? revealElementId,
    int? selectElementId,
  });
}
