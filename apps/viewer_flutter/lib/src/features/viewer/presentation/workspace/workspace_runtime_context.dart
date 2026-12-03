import 'package:flutter/material.dart';

import '../../../../app/composition/viewer_app_dependencies.dart';
import '../../../../app/settings/app_settings_model.dart';
import '../../../../core/application/concurrency/async_serial_queue.dart';
import '../../../../core/application/engine/viewer_project_session.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../plugins/architectural_style_renderer/architectural_style_plugin.dart';
import '../../../../plugins/object_pattern_style/object_pattern_style_plugin.dart';
import '../../../authoring/application/geometry/wall_authoring_geometry.dart';
import '../../../authoring/presentation/clipboard/bim_clipboard_service.dart';
import '../../../authoring/presentation/tools/level_tool_controller.dart';
import '../../../authoring/presentation/tools/opening_tool_controller.dart';
import '../../../authoring/presentation/tools/stair_tool_controller.dart';
import '../../../authoring/presentation/tools/surface_tool_controller.dart';
import '../../../authoring/presentation/tools/trim_extend_tool_controller.dart';
import '../../../authoring/presentation/tools/wall_tool_controller.dart';
import '../../../authoring/presentation/viewer_draft_session_controller.dart';
import '../../../documentation/presentation/sheet_workspace_controller.dart';
import '../../../elements/presentation/inspector_controller.dart';
import '../../../projects/application/project_lifecycle_service.dart';
import '../../../projects/application/project_persistence_service.dart';
import '../../../projects/application/project_session_controller.dart';
import '../../../projects/infrastructure/project_recovery_store.dart';
import '../../application/navigation/view_navigation_coordinator.dart';
import '../../application/scene_view_service.dart';
import '../../application/workspace/view_workspace_store.dart';
import '../selection_controller.dart';
import '../viewport/render_scene_viewport_controller.dart';
import '../viewport/render_scene_viewport_types.dart';
import 'viewer_home_page.dart';
import 'viewer_workspace_ui_controller.dart';
import 'workspace_session_state.dart';

/// Shared runtime services, state controllers, tool controllers, and Flutter
/// host hooks owned by a mounted [ViewerHomePage] workspace.
class WorkspaceRuntimeContext {
  WorkspaceRuntimeContext({
    required this.dependencies,
    required this.projectSession,
    required this.projectLifecycle,
    required this.projectPersistence,
    required this.sceneViews,
    required this.uiController,
    required this.sessionState,
    required this.draftSession,
    required this.viewportController,
    required this.selectionController,
    required this.inspectorController,
    required this.wallTool,
    required this.levelTool,
    required this.openingTool,
    required this.surfaceTool,
    required this.stairTool,
    required this.trimTool,
    required this.clipboard,
    required this.styleController,
    required this.objectStyleRegistry,
    required this.sheetWorkspace,
    required this.viewWorkspace,
    required this.viewNavigation,
    required this.sceneCommitQueue,
    required this.recoveryStore,
    required this.projectPreviewBoundaryKey,
    required this.defaultWallThicknessMeters,
    required this.defaultWallHeightMeters,
    required this.nativeFirstIfcThresholdBytes,
    required this.getContext,
    required this.getWidget,
    required this.isMounted,
    required this.notifyState,
    required this.traceAndroidMutation,
    required this.resolvePlanPick,
    required this.mergeCustomizationsIntoScene,
    required this.runViewNavigation,
    required this.runStrictViewNavigation,
    required this.applySettingsToWorkspace,
  });

  final ViewerAppDependencies dependencies;
  final ProjectSessionController<ViewerEngineSession> projectSession;
  final ProjectLifecycleService<ViewerEngineSession> projectLifecycle;
  final ProjectPersistenceService projectPersistence;
  final SceneViewService sceneViews;
  final ViewerWorkspaceUiController uiController;
  final WorkspaceSessionState sessionState;
  final ViewerDraftSessionController draftSession;
  final RenderSceneViewportController viewportController;
  final SelectionController selectionController;
  final InspectorController inspectorController;
  final WallToolController wallTool;
  final LevelToolController levelTool;
  final OpeningToolController openingTool;
  final SurfaceToolController surfaceTool;
  final StairToolController stairTool;
  final TrimExtendToolController trimTool;
  final BimClipboardService clipboard;
  final ArchitecturalStyleController styleController;
  final ObjectStyleRegistry objectStyleRegistry;
  final SheetWorkspaceController sheetWorkspace;
  final ViewWorkspaceStore viewWorkspace;
  final ViewNavigationCoordinator viewNavigation;
  final AsyncSerialQueue sceneCommitQueue;
  final ProjectRecoveryStore recoveryStore;
  final GlobalKey projectPreviewBoundaryKey;
  final double defaultWallThicknessMeters;
  final double defaultWallHeightMeters;
  final int nativeFirstIfcThresholdBytes;
  final BuildContext Function() getContext;
  final ViewerHomePage Function() getWidget;
  final bool Function() isMounted;
  final void Function(VoidCallback) notifyState;
  final void Function(String) traceAndroidMutation;
  final RenderSceneObject? Function(
    RenderScenePoint,
    Set<String>,
    double,
  ) resolvePlanPick;
  final RenderScene Function(RenderScene) mergeCustomizationsIntoScene;
  final Future<void> Function(Future<void> Function()) runViewNavigation;
  final Future<void> Function(Future<void> Function()) runStrictViewNavigation;
  final void Function(ViewerAppSettings) applySettingsToWorkspace;

  RenderScene? wallSnapIndexScene;
  WallSnapIndex? wallSnapIndex;
  int? wallSnapIndexLevelId;
  int? wallSnapIndexExcludeWallId;

  void setWallSnapIndexCache(
    WallSnapIndex? index,
    RenderScene? scene,
    int? levelId,
    int? excludeWallId,
  ) {
    wallSnapIndex = index;
    wallSnapIndexScene = scene;
    wallSnapIndexLevelId = levelId;
    wallSnapIndexExcludeWallId = excludeWallId;
  }

  ViewerEngineSession? get engineRepository => projectSession.session;
  bool get engineBackedMode => projectSession.isEngineBacked;
  bool get workspaceBusy =>
      uiController.isBusy || uiController.isViewNavigationBusy;
  bool get snapDraftToGrid =>
      sessionState.settings.snappingEnabled && sessionState.settings.gridSnap;
  double get gridStepMeters => sessionState.settings.gridSpacing;

  bool get isSurfaceAuthoring =>
      draftSession.interactionMode == RenderSceneInteractionMode.addFloor ||
      draftSession.interactionMode == RenderSceneInteractionMode.addSlab ||
      draftSession.interactionMode == RenderSceneInteractionMode.addCeiling ||
      draftSession.interactionMode == RenderSceneInteractionMode.addRoof;

  Set<String> get authoringPickKinds => switch (draftSession.interactionMode) {
        RenderSceneInteractionMode.addDoor ||
        RenderSceneInteractionMode.addWindow ||
        RenderSceneInteractionMode.trimExtend =>
          const <String>{'wall'},
        RenderSceneInteractionMode.addFloor ||
        RenderSceneInteractionMode.addSlab ||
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
}
