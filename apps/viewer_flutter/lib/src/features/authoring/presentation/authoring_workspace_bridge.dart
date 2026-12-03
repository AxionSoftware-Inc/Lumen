import 'package:flutter/material.dart';

import '../../../core/application/concurrency/async_serial_queue.dart';
import '../../../core/application/engine/viewer_project_session.dart';
import '../../../core/application/render_scene/render_scene_models.dart';
import '../../viewer/application/workspace/view_workspace_store.dart';
import '../../viewer/presentation/selection_controller.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../viewer/presentation/workspace/workspace_session_state.dart';
import '../application/authoring_command_service.dart';
import '../application/geometry/wall_authoring_geometry.dart';
import '../application/unified_scene_mutation_coordinator.dart';
import 'authoring_state_coordinator.dart';
import 'clipboard/bim_clipboard_service.dart';
import 'draft_confirm_coordinator.dart';
import 'levels/level_commands_controller.dart';
import 'tools/level_tool_controller.dart';
import 'tools/opening_tool_controller.dart';
import 'tools/stair_and_room_viewport_handlers.dart';
import 'tools/stair_tool_controller.dart';
import 'tools/surface_editing_viewport_handler.dart';
import 'tools/surface_tool_controller.dart';
import 'tools/trim_extend_tool_controller.dart';
import 'tools/viewport_input_coordinator.dart';
import 'tools/viewport_move_start_handlers.dart';
import 'tools/wall_drafting_viewport_handler.dart';
import 'tools/wall_editing_viewport_handler.dart';
import 'tools/wall_tool_controller.dart';
import 'viewer_draft_session_controller.dart';

/// Groups the ten authoring coordinators so they can invoke peer authoring
/// actions directly without forwarding callback lambdas.
class AuthoringCoordinatorHub {
  late AuthoringStateCoordinator state;
  late DraftConfirmCoordinator draftConfirm;
  late LevelCommandsController levels;
  late ViewportInputCoordinator input;
  late ViewportMoveStartHandlers moveStart;
  late WallDraftingViewportHandler wallDrafting;
  late WallEditingViewportHandler wallEditing;
  late SurfaceEditingViewportHandler surfaceEditing;
  late StairViewportHandler stair;
  late RoomViewportHandler room;
}

/// Workspace contract consumed by `features/authoring/presentation/` without
/// importing workspace bundle internals.
abstract interface class AuthoringWorkspaceBridge {
  ViewerWorkspaceUiController get uiController;
  WorkspaceSessionState get sessionState;
  ViewerDraftSessionController get draftSession;
  WallToolController get wallTool;
  LevelToolController get levelTool;
  OpeningToolController get openingTool;
  SurfaceToolController get surfaceTool;
  StairToolController get stairTool;
  TrimExtendToolController get trimTool;
  BimClipboardService get clipboard;
  RenderSceneViewportController get viewportController;
  SelectionController get selectionController;
  ViewWorkspaceStore get viewWorkspace;
  AsyncSerialQueue get sceneCommitQueue;
  AuthoringCommandService get authoringCommands;
  UnifiedSceneMutationCoordinator get mutationCoordinator;

  double get defaultWallThicknessMeters;
  double get defaultWallHeightMeters;

  BuildContext Function() get getContext;
  bool Function() get isMounted;
  void Function(VoidCallback) get notifyState;
  void Function(String message) get traceAndroidMutation;

  bool get isEngineBacked;
  ViewerEngineSession? get engineRepository;
  bool get snapDraftToGrid;
  double get gridStepMeters;

  WallSnapIndex? get wallSnapIndex;
  RenderScene? get wallSnapIndexScene;
  int? get wallSnapIndexLevelId;
  int? get wallSnapIndexExcludeWallId;
  void setWallSnapIndexCache(
    WallSnapIndex? index,
    RenderScene? scene,
    int? levelId,
    int? excludeWallId,
  );

  RenderSceneLevel? activeLevel(RenderScene scene);
  double activeLevelElevation(RenderScene scene);
  double activeLevelDefaultWallHeight(RenderScene scene);
  RenderSceneLevel? nextHigherLevel(RenderScene scene, int baseLevelId);
  RenderSceneLevel? pickLevelAtElevation(
    RenderScene scene,
    RenderScenePoint? modelPoint, {
    double toleranceMeters = 1.4,
  });
  int? resolveInitialLevelId(RenderScene scene, {int? preferred});

  Future<void> setActiveLevel(int? levelId);
  Future<void> setProjectionMode(RenderSceneProjectionMode mode);
  Future<void> openElevationViewTab(RenderSceneProjectionMode mode);
  Future<void> openSectionViewTab(RenderSceneSection section);

  Set<String> defaultVisibleKindsForProjection(RenderScene scene);
  Set<String> sanitizeVisibleKinds({
    required RenderScene scene,
    required Set<String> visibleKinds,
  });
  Set<String> ensurePlanCoreVisibility(Set<String> kinds, RenderScene scene);
  RenderScene sceneForViewport(RenderScene scene);
  RenderScene mergeCustomizationsIntoScene(RenderScene baseScene);

  RenderSceneObject? resolvePlanPick(
    RenderScenePoint point,
    Set<String> allowedKinds,
    double toleranceMeters,
  );
  RenderSceneObject? findWallNearPlanPoint(
    RenderScene scene,
    RenderScenePoint point, {
    double toleranceMeters = 0.45,
  });

  Future<void> handleAddSectionTap(RenderScenePoint? modelPoint);
  Future<void> handleAddColumnTap(RenderScenePoint? modelPoint);
  Future<void> handleAddBeamTap(RenderScenePoint? modelPoint);
  void handleAddBeamHover(RenderSceneTapDetails details);
  void updateSectionDraftPreview(RenderScenePoint start, RenderScenePoint end);
  Future<void> commitSectionDraft(
    RenderScenePoint start,
    RenderScenePoint end, {
    BuildContext? context,
  });
  void scheduleRecoveryAutosave();
}
