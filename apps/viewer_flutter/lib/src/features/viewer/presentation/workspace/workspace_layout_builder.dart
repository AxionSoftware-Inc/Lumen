import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../../../app/composition/viewer_app_dependencies.dart';
import '../../../../app/settings/app_settings_model.dart';
import '../../../../app/settings/app_settings_presentation.dart';
import '../../../../app/settings/app_settings_store.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/disciplines/bim_discipline.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../../core/presentation/design_system/arvela_brand.dart';
import '../../../../viewer_app.dart';
import '../../../authoring/application/scene/render_scene_editor.dart';
import '../../../authoring/presentation/tools/opening_tool_controller.dart';
import '../../../authoring/presentation/tools/surface_tool_controller.dart';
import '../../../authoring/presentation/viewer_draft_session_controller.dart';
import '../../../documentation/application/document_models.dart';
import '../../../documentation/presentation/sheet_canvas.dart';
import '../../../documentation/presentation/sheet_workspace_controller.dart';
import '../../../elements/presentation/inspector_controller.dart';
import '../../../projects/application/project_persistence_service.dart';
import '../../../schedules/domain/project_schedule_kind.dart';
import '../../../schedules/presentation/quantity_schedule_dialog.dart';
import '../../domain/view/view_configuration.dart';
import '../../application/viewport/viewer_viewport_scene_policy.dart';
import '../../application/workspace/opened_view_tab.dart';
import '../../application/workspace/view_workspace_store.dart';
import '../viewport/plan_scene_picture_cache.dart';
import '../viewport/render_scene_viewport_controller.dart';
import '../viewport/render_scene_viewport_planar.dart';
import '../viewport/render_scene_viewport_types.dart';
import '../viewport/render_scene_viewport_widget.dart';
import '../../../../plugins/architectural_style_renderer/architectural_style_plugin.dart';
import 'opened_view_tab_bar.dart';
import 'viewer_home_page.dart';
import 'viewer_workspace_ui_controller.dart';
import 'workspace_coordinator_bundle.dart';
import 'workspace_runtime_context.dart';
import 'workspace_session_state.dart';
import 'workspace_chrome.dart';
import 'workspace_draft_action_bars.dart';
import 'workspace_error_banner.dart';
import 'workspace_render_camera_actions.dart';
import 'workspace_scene_interaction_coordinator.dart';
import 'workspace_side_panel_host.dart';

/// Builds the main workspace scaffold, toolbars, viewport stack, and dialogs.
class WorkspaceLayoutBuilder {
  const WorkspaceLayoutBuilder({
    required this.runtime,
    required this.bundle,
  });

  final WorkspaceRuntimeContext runtime;
  final WorkspaceCoordinatorBundle bundle;

  ViewerWorkspaceUiController get uiController => runtime.uiController;
  WorkspaceSessionState get sessionState => runtime.sessionState;
  ViewerDraftSessionController get draftSession => runtime.draftSession;
  OpeningToolController get openingTool => runtime.openingTool;
  SurfaceToolController get surfaceTool => runtime.surfaceTool;
  RenderSceneViewportController get viewportController =>
      runtime.viewportController;
  SheetWorkspaceController get sheetWorkspace => runtime.sheetWorkspace;
  ViewWorkspaceStore get viewWorkspace => runtime.viewWorkspace;
  InspectorController get inspectorController => runtime.inspectorController;
  ArchitecturalStyleController get styleController => runtime.styleController;
  WorkspaceSidePanelBuilder get sidePanelBuilder => bundle.sidePanelBuilder;
  WorkspaceSceneInteractionCoordinator get sceneInteractions =>
      bundle.sceneInteractionCoordinator;
  ProjectPersistenceService get projectPersistence =>
      runtime.projectPersistence;
  ViewerAppDependencies get dependencies => runtime.dependencies;
  GlobalKey get projectPreviewBoundaryKey => runtime.projectPreviewBoundaryKey;
  BuildContext Function() get getContext => runtime.getContext;
  ViewerHomePage Function() get getWidget => runtime.getWidget;
  bool Function() get isMounted => runtime.isMounted;
  void Function(VoidCallback fn) get notifyState => runtime.notifyState;
  String? getActiveViewTabId() => runtime.viewWorkspace.activeTabId;
  List<OpenedViewTab> getOpenedViewTabs() => runtime.viewWorkspace.tabs;
  bool isEngineBacked() => runtime.engineBackedMode;
  bool isWorkspaceBusy() => runtime.workspaceBusy;
  bool isSurfaceAuthoring() => runtime.isSurfaceAuthoring;
  Set<String> getAuthoringPickKinds() => runtime.authoringPickKinds;
  Map<String, RenderScene> getSheetViewScenes() =>
      runtime.viewWorkspace.sheetScenes;
  RenderScene? getSheetSourceScene() => runtime.viewWorkspace.sheetSourceScene;
  bool canUndoDraft() => runtime.surfaceTool.canUndo;
  bool draftCanConfirm() => bundle.draftConfirmCoordinator.canConfirm;
  RenderScene sceneForViewport(RenderScene scene) =>
      bundle.viewStateCoordinator.policy.sceneForViewport(scene);
  OpenedViewTab? openedViewTabById(String id) =>
      runtime.viewWorkspace.tabById(id);
  void handleEscapePressed() =>
      bundle.projectLifecycleCoordinator.handleEscapePressed();
  Future<void> rotateSelectedObject() =>
      bundle.authoringStateCoordinator.rotateSelectedObject();
  Future<void> redoProject() => bundle.projectStorageCoordinator.redoProject();
  Future<void> deleteSelectedObject() =>
      bundle.authoringStateCoordinator.deleteSelectedObject();
  Future<void> selectOpenedViewTab(String id) =>
      bundle.projectViewsCoordinator.selectOpenedViewTab(id);
  Future<void> closeOpenedViewTab(String id) =>
      bundle.projectViewsCoordinator.closeOpenedViewTab(id);
  Future<void> setInteractionMode(RenderSceneInteractionMode mode) =>
      bundle.authoringStateCoordinator.setInteractionMode(mode);
  Future<void> setViewCubeView(ViewportViewCubeView preset) =>
      bundle.viewCommandsController.setViewCubeView(preset);
  void previewViewCubeOrbit(ViewportViewCubeView preset) =>
      bundle.viewCommandsController.previewViewCubeOrbit(preset);
  Future<void> handleSceneTap(RenderSceneTapDetails details) =>
      bundle.inputCoordinator.handleSceneTap(details);
  void handleSceneHover(RenderSceneTapDetails details) =>
      bundle.inputCoordinator.handleSceneHover(details);
  RenderSceneObject? resolvePlanPick(
    RenderScenePoint point,
    Set<String> kinds,
    double tolerance,
  ) =>
      runtime.resolvePlanPick(point, kinds, tolerance);
  Future<void> moveSelectedLevelElevation(
    RenderSceneLevel level,
    String rawElevation,
  ) =>
      bundle.levelCommandsController
          .moveSelectedLevelElevation(level, rawElevation);
  Future<void> setProjectionMode(RenderSceneProjectionMode mode) =>
      bundle.viewCommandsController.setProjectionMode(mode);
  void setDisplayStyle(RenderSceneDisplayStyle style) =>
      bundle.viewCommandsController.setDisplayStyle(style);
  void updateActiveViewScale(int denominator) =>
      bundle.projectViewsCoordinator.updateActiveViewScale(denominator);
  void undoSurfaceDraft() =>
      bundle.authoringStateCoordinator.undoSurfaceDraft();
  void toggleBoundaryClosed() =>
      bundle.authoringStateCoordinator.toggleBoundaryClosed();
  Future<void> confirmDraft() => bundle.draftConfirmCoordinator.confirmDraft();
  Future<void> clearDraft() => bundle.authoringStateCoordinator.clearDraft();
  Future<void> undoProject() => bundle.projectStorageCoordinator.undoProject();
  Future<bool> placeSheetView(
    SheetViewReference view,
    double xMeters,
    double yMeters,
  ) =>
      bundle.projectViewsCoordinator.placeSheetView(view, xMeters, yMeters);
  void closeActiveSheet() => bundle.projectViewsCoordinator.closeActiveSheet();
  Future<void> exportActiveSheetPdf() =>
      bundle.projectStorageCoordinator.exportActiveSheetPdf();
  Future<void> openViewFromReference(SheetViewReference ref) =>
      bundle.projectViewsCoordinator.openViewFromReference(ref);
  Future<void> reloadCurrentScene() =>
      bundle.projectLifecycleCoordinator.reloadCurrentScene();
  Future<void> saveCurrentProject() =>
      bundle.projectStorageCoordinator.saveCurrentProject();
  Future<void> importIfc() => bundle.modelImportCoordinator.importModelFile();
  Future<void> exportIfc() => bundle.projectStorageCoordinator.exportIfc();
  Future<void> showImportModal() =>
      bundle.familyImportCommands.showImportModal(getContext());
  Future<void> loadFamilyIntoProject() =>
      bundle.familyImportCommands.loadFamilyIntoProject(getContext());
  Future<void> openMaterialManager() =>
      bundle.projectStorageCoordinator.openMaterialManager();
  Future<void> showProjectUnitsDialog() =>
      bundle.projectStorageCoordinator.showProjectUnitsDialog();
  Future<void> requestReturnToStart() =>
      bundle.projectStorageCoordinator.requestReturnToStart();
  void applySettingsToWorkspace(ViewerAppSettings settings) =>
      runtime.applySettingsToWorkspace(settings);
  void setOrbitProjectionStyle(RenderSceneOrbitProjectionStyle style) =>
      bundle.viewCommandsController.setOrbitProjectionStyle(style);
  Future<void> createCamera3dViewTab() =>
      bundle.projectViewsCoordinator.createCamera3dViewTab();
  Future<void> clearSelection() =>
      bundle.authoringStateCoordinator.clearSelection();

  bool get _isScheduleWorkspace {
    final tabId = getActiveViewTabId();
    return tabId != null &&
        openedViewTabById(tabId)?.kind == OpenedViewKind.schedule;
  }

  bool get _showAuthoringToolbar {
    // The product is a visualization workspace; model authoring is not
    // exposed here. The import and renderer still share the existing engine.
    return false;
  }

  Widget buildWorkspace(BuildContext context) {
    final fullScene = sessionState.scene;
    final scene = fullScene == null ? null : sceneForViewport(fullScene);
    final inspectorTarget = inspectorController.targetFor(fullScene);

    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
        SingleActivator(LogicalKeyboardKey.keyZ, meta: true):
            _UndoWorkspaceIntent(),
        SingleActivator(LogicalKeyboardKey.keyZ, control: true):
            _UndoWorkspaceIntent(),
        SingleActivator(LogicalKeyboardKey.keyZ, meta: true, shift: true):
            _RedoWorkspaceIntent(),
        SingleActivator(LogicalKeyboardKey.keyY, meta: true):
            _RedoWorkspaceIntent(),
        SingleActivator(LogicalKeyboardKey.keyY, control: true):
            _RedoWorkspaceIntent(),
        SingleActivator(LogicalKeyboardKey.delete):
            _DeleteSelectionWorkspaceIntent(),
        SingleActivator(LogicalKeyboardKey.backspace):
            _DeleteSelectionWorkspaceIntent(),
        SingleActivator(LogicalKeyboardKey.space):
            _RotateSelectionWorkspaceIntent(),
        SingleActivator(LogicalKeyboardKey.keyR):
            _RotateSelectionWorkspaceIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          DismissIntent: CallbackAction<DismissIntent>(
            onInvoke: (DismissIntent intent) {
              handleEscapePressed();
              return null;
            },
          ),
          _RotateSelectionWorkspaceIntent:
              CallbackAction<_RotateSelectionWorkspaceIntent>(
            onInvoke: (_RotateSelectionWorkspaceIntent intent) {
              unawaited(rotateSelectedObject());
              return null;
            },
          ),
          _UndoWorkspaceIntent: CallbackAction<_UndoWorkspaceIntent>(
            onInvoke: (_UndoWorkspaceIntent intent) {
              _handleWorkspaceUndo();
              return null;
            },
          ),
          _RedoWorkspaceIntent: CallbackAction<_RedoWorkspaceIntent>(
            onInvoke: (_RedoWorkspaceIntent intent) {
              if (sessionState.canRedo) {
                unawaited(redoProject());
              }
              return null;
            },
          ),
          _DeleteSelectionWorkspaceIntent:
              CallbackAction<_DeleteSelectionWorkspaceIntent>(
            onInvoke: (_DeleteSelectionWorkspaceIntent intent) {
              unawaited(deleteSelectedObject());
              return null;
            },
          ),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            resizeToAvoidBottomInset: false,
            appBar: buildAppBar(context, fullScene, scene),
            body: Column(
              children: <Widget>[
                Expanded(
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: <Widget>[
                            _buildViewportPanel(context),
                            if (getOpenedViewTabs().isNotEmpty)
                              Positioned(
                                top: 8,
                                left: _showAuthoringToolbar &&
                                        uiController.authoringToolDockSide ==
                                            AuthoringToolDockSide.left
                                    ? 74
                                    : 10,
                                right: _showAuthoringToolbar &&
                                        uiController.authoringToolDockSide ==
                                            AuthoringToolDockSide.right
                                    ? 74
                                    : 10,
                                child: OpenedViewTabBar(
                                  tabs: List<OpenedViewTab>.unmodifiable(
                                    getOpenedViewTabs(),
                                  ),
                                  activeTabId: getActiveViewTabId(),
                                  enabled: !isWorkspaceBusy(),
                                  onSelect: (tabId) => unawaited(
                                    selectOpenedViewTab(tabId),
                                  ),
                                  onClose: (tabId) => unawaited(
                                    closeOpenedViewTab(tabId),
                                  ),
                                ),
                              ),
                            if (_showAuthoringToolbar)
                              Positioned(
                                left: uiController.authoringToolDockSide ==
                                        AuthoringToolDockSide.left
                                    ? 0
                                    : null,
                                right: uiController.authoringToolDockSide ==
                                        AuthoringToolDockSide.right
                                    ? 0
                                    : null,
                                top: 0,
                                bottom: 0,
                                width: 74,
                                child: _buildAuthoringToolPalette(scene),
                              ),
                            if (!uiController.showSidePanel)
                              Positioned(
                                right: _showAuthoringToolbar &&
                                        uiController.authoringToolDockSide ==
                                            AuthoringToolDockSide.right
                                    ? 78
                                    : 0,
                                top: 68,
                                child: _buildShowSidePanelButton(context),
                              ),
                          ],
                        ),
                      ),
                      if (uiController.showSidePanel)
                        sidePanelBuilder.buildSidePanel(
                          context: context,
                          scene: fullScene,
                          inspectorTarget: inspectorTarget,
                        ),
                    ],
                  ),
                ),
                if (uiController.loadError != null)
                  WorkspaceErrorBanner(message: uiController.loadError!),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildShowSidePanelButton(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Semantics(
      button: true,
      label: 'Show Project Browser',
      child: Material(
        color: colors.surface,
        elevation: 3,
        shadowColor: Colors.black.withValues(alpha: 0.2),
        borderRadius: const BorderRadius.horizontal(
          left: Radius.circular(8),
        ),
        child: InkWell(
          borderRadius: const BorderRadius.horizontal(
            left: Radius.circular(8),
          ),
          onTap: () {
            notifyState(() {
              uiController.showSidePanel = true;
              uiController.sidePanelTab = WorkspaceSidePanelTab.projectBrowser;
            });
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: const BorderRadius.horizontal(
                left: Radius.circular(8),
              ),
              border: Border(
                left: isDark ? ArvelaBorders.sideDark : ArvelaBorders.sideLight,
                top: isDark ? ArvelaBorders.sideDark : ArvelaBorders.sideLight,
                bottom:
                    isDark ? ArvelaBorders.sideDark : ArvelaBorders.sideLight,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.chevron_left_rounded,
                  size: 20,
                  color: colors.primary,
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.account_tree_outlined,
                  size: 16,
                  color: colors.onSurface,
                ),
                const SizedBox(width: 5),
                Text(
                  'Project Browser',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAuthoringToolPalette(RenderScene? scene) {
    return AuthoringToolPalette(
      key: const ValueKey<String>('authoring-tool-palette'),
      mode: draftSession.interactionMode,
      activeDiscipline: uiController.activeDiscipline,
      enabled: scene != null &&
          !isWorkspaceBusy() &&
          sheetWorkspace.activeSheet == null &&
          !_isScheduleWorkspace,
      dockSide: uiController.authoringToolDockSide,
      onModeChanged: setInteractionMode,
    );
  }

  void _setAuthoringToolDockSide(AuthoringToolDockSide side) {
    if (uiController.authoringToolDockSide == side) return;
    notifyState(() => uiController.authoringToolDockSide = side);
  }

  PreferredSizeWidget buildAppBar(
    BuildContext context,
    RenderScene? fullScene,
    RenderScene? viewportScene,
  ) {
    return WorkspaceAppBar(
      visualizerOnly: true,
      statusMessage: uiController.statusMessage,
      busy: isWorkspaceBusy(),
      engineBacked: isEngineBacked(),
      hasScene: fullScene != null,
      hasSelection: viewportController.selectedElementIds.isNotEmpty ||
          viewportController.selectedElementId != null,
      browserVisible: uiController.showSidePanel &&
          uiController.sidePanelTab == WorkspaceSidePanelTab.projectBrowser,
      inspectorVisible: uiController.showSidePanel &&
          uiController.sidePanelTab == WorkspaceSidePanelTab.inspector,
      activeSectionName: sessionState.activeSectionView?.name,
      onExitSection: sessionState.activeSectionView == null
          ? null
          : () => setProjectionMode(RenderSceneProjectionMode.isometric),
      onSave: saveCurrentProject,
      canUndo: sessionState.canUndo || canUndoDraft(),
      canRedo: sessionState.canRedo && !canUndoDraft(),
      onUndo: _handleWorkspaceUndo,
      onRedo: () => unawaited(redoProject()),
      onRotate: () => unawaited(rotateSelectedObject()),
      onDeleteSelection: () => unawaited(deleteSelectedObject()),
      onToggleRender: _toggleRenderMode,
      isRenderActive: styleController.isEnabled,
      is3D: sessionState.projectionMode.is3D,
      onImport: showImportModal,
      onImportIfc: importIfc,
      onLoadFamily: loadFamilyIntoProject,
      onExportIfc: exportIfc,
      onProjectUnits: showProjectUnitsDialog,
      onOpenMaterials: openMaterialManager,
      onReload: reloadCurrentScene,
      onClearSelection: clearSelection,
      onToggleBrowser: toggleProjectBrowserPanel,
      onToggleInspector: toggleInspectorPanel,
      onSettings: _openSettingsDialog,
      activeDiscipline: uiController.activeDiscipline,
      onDisciplineChanged: _setActiveDiscipline,
      onReturnToStart:
          getWidget().onReturnToStart == null ? null : requestReturnToStart,
    );
  }

  void _setActiveDiscipline(BimDiscipline discipline) {
    if (uiController.activeDiscipline == discipline) return;
    final fullScene = sessionState.scene;
    notifyState(() {
      uiController.activeDiscipline = discipline;
      uiController.statusMessage =
          '${discipline.label} bo‘limi faollashtirildi.';
      if (fullScene != null) {
        final policy = bundle.viewStateCoordinator.policy;
        if (sessionState.usesProjectionDefaultVisibility) {
          sessionState.visibleKinds =
              bundle.viewStateCoordinator.defaultVisibleKindsForProjection(
            fullScene,
          );
        } else {
          final updated = <String>{...sessionState.visibleKinds};
          if (discipline == BimDiscipline.structure) {
            updated.addAll(ViewerViewportScenePolicy.structureOnlyKinds);
            updated.add('proxy');
          } else if (discipline == BimDiscipline.mep) {
            updated.addAll(ViewerViewportScenePolicy.mepKinds);
            updated.add('proxy');
          } else if (discipline == BimDiscipline.architecture &&
              fullScene.kindCounts.containsKey('proxy')) {
            updated.add('proxy');
          }
          sessionState.visibleKinds = policy.sanitizeVisibleKinds(
            visibleKinds: updated,
            scene: fullScene,
          );
        }
      }
    });
    PlanScenePictureCache.instance.invalidate();
    unawaited(_syncViewportForDiscipline(discipline));
  }

  Future<void> _syncViewportForDiscipline(BimDiscipline discipline) async {
    viewportController.setActiveDiscipline(discipline);
    await setInteractionMode(RenderSceneInteractionMode.select);
    final fullScene = sessionState.scene;
    if (discipline == BimDiscipline.architecture && fullScene != null) {
      final hasSelectedStructural = viewportController.selectedElementIds.any(
        (id) {
          final obj = fullScene.objectByStableId(id);
          return obj != null &&
              ViewerViewportScenePolicy.isStructuralObject(obj);
        },
      );
      if (hasSelectedStructural) {
        await clearSelection();
      }
    }
    if (fullScene == null) return;
    await viewportController.setVisibleKinds(sessionState.visibleKinds);
    await viewportController.updateRenderScene(
      sceneForViewport(fullScene),
      preserveNativeGeometry: false,
      syncCompatibilitySceneWithNativeGeometry: false,
      visibleKinds: sessionState.visibleKinds,
    );
  }

  Future<void> _openSettingsDialog() async {
    final context = getContext();
    final currentSettings = await ViewerAppSettingsStore.load();
    if (!isMounted()) return;
    await showDialog<void>(
      context: context,
      builder: (context) => ViewerSettingsDialog(
        appTheme: getWidget().appTheme,
        viewportTheme: getWidget().viewportTheme.name == 'amoledBlack'
            ? AppViewportTheme.amoledBlack
            : (getWidget().viewportTheme.name == 'standardDark'
                ? AppViewportTheme.standardDark
                : AppViewportTheme.light),
        largeTouchTargets: getWidget().largeTouchTargets,
        highContrast: getWidget().highContrast,
        textScale: getWidget().textScale,
        settings: currentSettings,
        onAppThemeChanged: (theme) =>
            getWidget().onAppThemeChanged?.call(theme),
        onViewportThemeChanged: (theme) {
          getWidget().onViewportThemeChanged?.call(theme);
          viewportController.setViewportTheme(theme.renderSceneTheme);
        },
        onLargeTouchTargetsChanged: (val) =>
            getWidget().onLargeTouchTargetsChanged?.call(val),
        onHighContrastChanged: (val) =>
            getWidget().onHighContrastChanged?.call(val),
        onTextScaleChanged: (val) => getWidget().onTextScaleChanged?.call(val),
        onSettingsChanged: (updated) async {
          getWidget().onSettingsChanged?.call(updated);
          applySettingsToWorkspace(updated);
          if (updated.lengthUnit != sessionState.units.length ||
              updated.angleUnit != sessionState.units.angle) {
            final isImperial =
                updated.lengthUnit == 'foot' || updated.lengthUnit == 'inch';
            await projectPersistence.setUnitSettings(
              system: isImperial ? 'imperial' : 'metric',
              length: updated.lengthUnit,
              angle: updated.angleUnit,
            );
          }
          notifyState(() {
            uiController.statusMessage = 'Sozlamalar saqlandi.';
          });
        },
      ),
    );
  }

  void toggleProjectBrowserPanel() {
    notifyState(() {
      if (!uiController.showSidePanel ||
          uiController.sidePanelTab != WorkspaceSidePanelTab.projectBrowser) {
        uiController.showSidePanel = true;
        uiController.sidePanelTab = WorkspaceSidePanelTab.projectBrowser;
      } else {
        uiController.showSidePanel = false;
      }
    });
  }

  void toggleInspectorPanel() {
    notifyState(() {
      if (!uiController.showSidePanel ||
          uiController.sidePanelTab != WorkspaceSidePanelTab.inspector) {
        uiController.showSidePanel = true;
        uiController.sidePanelTab = WorkspaceSidePanelTab.inspector;
      } else {
        uiController.showSidePanel = false;
      }
    });
  }

  void selectSidePanelTab(WorkspaceSidePanelTab tab) {
    notifyState(() {
      uiController.showSidePanel = true;
      uiController.sidePanelTab = tab;
    });
  }

  void _showCameraControls() {
    unawaited(
      WorkspaceRenderCameraActions.showCameraMenu(
        context: getContext(),
        viewWorkspace: viewWorkspace,
        isPlanView: sessionState.projectionMode.isPlanar,
        onPlaceCameraOnPlan:
            bundle.projectViewsCoordinator.startCameraPlacement,
        onSaveCurrentViewAsCamera: createCamera3dViewTab,
        onApplyHumanEyeHeight: applyHumanEyeHeight,
        onOpenCamera: bundle.projectViewsCoordinator.openViewTab,
        onRenderCamera: (cam) async {
          await bundle.projectViewsCoordinator.openViewTab(cam);
          await openRenderDialog();
        },
        onRenameCamera: (id, newLabel) async =>
            bundle.projectViewsCoordinator.renameCameraView(id, newLabel),
        onDeleteCamera: bundle.projectViewsCoordinator.deleteCameraView,
      ),
    );
  }

  Future<void> openRenderDialog() =>
      WorkspaceRenderCameraActions.openRenderDialog(
        context: getContext(),
        isMounted: isMounted,
        sessionState: sessionState,
        viewportController: viewportController,
        viewWorkspace: viewWorkspace,
        styleController: styleController,
      );

  void _toggleRenderMode() {
    unawaited(openRenderDialog());
  }

  void applyHumanEyeHeight() {
    final levelElevation = sessionState.scene
            ?.levelById(sessionState.activeLevelId)
            ?.elevationMeters ??
        0.0;
    WorkspaceRenderCameraActions.applyHumanEyeHeight(
      context: getContext(),
      viewportController: viewportController,
      setOrbitProjectionStyle: setOrbitProjectionStyle,
      levelElevationMeters: levelElevation,
    );
  }

  Widget _buildViewportPanel(BuildContext context) {
    final sheet = sheetWorkspace.activeSheet;
    final scene = sessionState.scene;
    final activeTab = getActiveViewTabId() == null
        ? null
        : openedViewTabById(getActiveViewTabId()!);
    final isSchedule =
        scene != null && activeTab?.kind == OpenedViewKind.schedule;
    final isSheet = !isSchedule && sheet != null && scene != null;
    final topTabInset = getOpenedViewTabs().isNotEmpty ? 52.0 : 0.0;
    final activeIndex = isSchedule ? 1 : (isSheet ? 2 : 0);

    return IndexedStack(
      index: activeIndex,
      children: <Widget>[
        _buildLiveViewportStack(
          context,
          activeTab,
          includePreviewKey: activeIndex == 0,
        ),
        if (isSchedule)
          Padding(
            padding: EdgeInsets.only(top: topTabInset),
            child: RepaintBoundary(
              key: projectPreviewBoundaryKey,
              child: QuantityScheduleWorkspace(
                scene: scene,
                kind: activeTab?.scheduleKind ?? ProjectScheduleKind.rooms,
                csvExportService: dependencies.scheduleCsvExport,
                selectedElementIds: viewportController.selectedElementIds
                    .map(int.tryParse)
                    .whereType<int>()
                    .toSet(),
              ),
            ),
          )
        else
          const SizedBox.shrink(),
        if (isSheet)
          Padding(
            padding: EdgeInsets.only(top: topTabInset),
            child: RepaintBoundary(
              key: projectPreviewBoundaryKey,
              child: SheetCanvas(
                controller: sheetWorkspace,
                fallbackScene: getSheetSourceScene() ?? scene,
                resolvedScenes: getSheetViewScenes(),
                onPlaceView: placeSheetView,
                onClose: closeActiveSheet,
                onOpenPdf: exportActiveSheetPdf,
                onOpenView: openViewFromReference,
              ),
            ),
          )
        else
          const SizedBox.shrink(),
      ],
    );
  }

  Widget _buildLiveViewportStack(
    BuildContext context,
    OpenedViewTab? activeTab, {
    required bool includePreviewKey,
  }) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        RepaintBoundary(
          key: includePreviewKey ? projectPreviewBoundaryKey : null,
          child: Container(
            color: Theme.of(context).colorScheme.surface,
            child: RenderSceneViewport(
              controller: viewportController,
              activeView: activeTab,
              showViewCube: !sessionState.isCapturingProjectPreview,
              interactionMode: draftSession.interactionMode,
              onViewCubeChanged: setViewCubeView,
              onViewCubeOrbitChanged: previewViewCubeOrbit,
              onSceneTap: handleSceneTap,
              onSceneDragStart: sceneInteractions.handleSceneDragStart,
              onSceneDragUpdate: sceneInteractions.handleSceneDragUpdate,
              onSceneDragEnd: sceneInteractions.handleSceneDragEnd,
              onSceneMultiTouchStart:
                  sceneInteractions.handleSceneMultiTouchStart,
              onSceneMultiTouchEnd: sceneInteractions.handleSceneMultiTouchEnd,
              onSceneSecondaryTap: sceneInteractions.handleSceneSecondaryTap,
              onSceneHover: handleSceneHover,
              authoringPickKinds: getAuthoringPickKinds(),
              directSurfaceDrag: isSurfaceAuthoring() &&
                  (surfaceTool.drawMode ==
                          RenderSceneSurfaceDrawMode.rectangle ||
                      surfaceTool.drawMode ==
                          RenderSceneSurfaceDrawMode.polyline),
              planPickResolver: resolvePlanPick,
              onLevelElevationSubmitted: moveSelectedLevelElevation,
              draftSurfaceWallIds: surfaceTool.wallIds,
              draftWallThicknessMeters:
                  RenderSceneEditor.defaultWallThicknessMeters,
              draftWallHeightMeters: RenderSceneEditor.defaultWallHeightMeters,
              draftWallEditElementId:
                  draftSession.draftMoveTarget?.kindKey == 'wall'
                      ? draftSession.draftMoveTarget?.elementId
                      : null,
              showDiagnostics: uiController.showDiagnostics,
              units: sessionState.units,
            ),
          ),
        ),
        // The Section Box is drawn and manipulated in the native Filament
        // overlay so its border and clipping planes share one camera matrix.
        Positioned(
          right: 16,
          bottom: 16,
          child: ListenableBuilder(
            listenable: Listenable.merge(
                <Listenable>[styleController, viewportController]),
            builder: (context, _) => ViewportControlDeck(
              hasScene: sessionState.scene != null && !isWorkspaceBusy(),
              projectionMode: sessionState.projectionMode,
              displayStyle: sessionState.displayStyle,
              shadowsEnabled: viewportController.shadowsEnabled,
              onToggleShadows: () => viewportController
                  .setShadowsEnabled(!viewportController.shadowsEnabled),
              onProjectionChanged: setProjectionMode,
              onDisplayStyleChanged: setDisplayStyle,
              onCamera: _showCameraControls,
              scaleDenominator:
                  viewWorkspace.activeTab?.scaleDenominator ?? 100,
              onScaleChanged: updateActiveViewScale,
            ),
          ),
        ),
        if (isSurfaceAuthoring() &&
            (surfaceTool.points.isNotEmpty ||
                surfaceTool.canUndo ||
                draftSession.editingSurfaceTarget != null))
          Positioned(
            top: getOpenedViewTabs().isNotEmpty ? 52 : 14,
            left: 0,
            right: 0,
            child: Center(
              child: _buildSurfaceDraftActionBar(context),
            ),
          ),
        if (draftSession.interactionMode ==
                RenderSceneInteractionMode.addWallOpening &&
            openingTool.hostWall != null)
          Positioned(
            top: getOpenedViewTabs().isNotEmpty ? 52 : 14,
            left: 0,
            right: 0,
            child: Center(
              child: _buildWallOpeningDraftActionBar(context),
            ),
          ),
        if (isWorkspaceBusy())
          Positioned.fill(
            child: ColoredBox(
              color: Colors.black.withValues(alpha: 0.08),
              child: const Center(
                child: Card(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2.4),
                        ),
                        SizedBox(height: 14),
                        Text('Loading scene...'),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  void _handleWorkspaceUndo() {
    if (canUndoDraft()) {
      undoSurfaceDraft();
    } else if (sessionState.canUndo) {
      unawaited(undoProject());
    }
  }

  Widget _buildSurfaceDraftActionBar(BuildContext context) {
    final pointsCount = surfaceTool.points.length;
    return SurfaceDraftActionBar(
      drawMode: surfaceTool.drawMode,
      boundaryClosed: surfaceTool.boundaryClosed,
      pointsCount: pointsCount,
      wallCount: surfaceTool.wallIds.length,
      canUndo: canUndoDraft(),
      canClose: pointsCount >= 3 && !surfaceTool.boundaryClosed,
      canConfirm: draftCanConfirm(),
      onUndo: undoSurfaceDraft,
      onCloseBoundary: toggleBoundaryClosed,
      onConfirm: () => unawaited(confirmDraft()),
      onCancel: () => unawaited(clearDraft()),
    );
  }

  Widget _buildWallOpeningDraftActionBar(BuildContext context) {
    return WorkspaceDraftActionBarShell(
      icon: Icons.crop_square_outlined,
      statusLabel:
          'Devor o‘yig‘i · L: ${sessionState.units.formatLength(openingTool.widthMeters)} | H: ${sessionState.units.formatLength(openingTool.heightMeters)}',
      canConfirm: draftCanConfirm(),
      onConfirm: () => unawaited(confirmDraft()),
      onCancel: () => unawaited(clearDraft()),
    );
  }
}

class _UndoWorkspaceIntent extends Intent {
  const _UndoWorkspaceIntent();
}

class _RedoWorkspaceIntent extends Intent {
  const _RedoWorkspaceIntent();
}

class _DeleteSelectionWorkspaceIntent extends Intent {
  const _DeleteSelectionWorkspaceIntent();
}

class _RotateSelectionWorkspaceIntent extends Intent {
  const _RotateSelectionWorkspaceIntent();
}
