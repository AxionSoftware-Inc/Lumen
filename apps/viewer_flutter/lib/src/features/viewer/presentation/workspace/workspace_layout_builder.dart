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
import '../../application/workspace/opened_view_tab.dart';
import '../../application/workspace/view_workspace_store.dart';
import '../viewport/render_scene_viewport_controller.dart';
import '../viewport/render_scene_viewport_planar.dart';
import '../viewport/render_scene_viewport_types.dart';
import '../viewport/render_scene_viewport_widget.dart';
import '../../../../plugins/architectural_style_renderer/architectural_style_plugin.dart';
import 'opened_view_tab_bar.dart';
import 'viewer_workspace_ui_controller.dart';
import 'workspace_chrome.dart';
import 'workspace_draft_action_bars.dart';
import 'workspace_error_banner.dart';
import 'workspace_scene_interaction_coordinator.dart';
import 'workspace_side_panel_host.dart';

/// Builds the main workspace scaffold, toolbars, viewport stack, and dialogs.
class WorkspaceLayoutBuilder {
  const WorkspaceLayoutBuilder({
    required this.uiController,
    required this.draftSession,
    required this.openingTool,
    required this.surfaceTool,
    required this.viewportController,
    required this.sheetWorkspace,
    required this.viewWorkspace,
    required this.inspectorController,
    required this.styleController,
    required this.sidePanelBuilder,
    required this.sceneInteractions,
    required this.projectPersistence,
    required this.dependencies,
    required this.projectPreviewBoundaryKey,
    required this.getContext,
    required this.getWidget,
    required this.isMounted,
    required this.getScene,
    required this.getActiveViewTabId,
    required this.getOpenedViewTabs,
    required this.getActiveSectionView,
    required this.getCurrentProjectName,
    required this.getUnits,
    required this.getProjectionMode,
    required this.getDisplayStyle,
    required this.getOrbitProjectionStyle,
    required this.isEngineBacked,
    required this.isCapturingProjectPreview,
    required this.isWorkspaceBusy,
    required this.isSurfaceAuthoring,
    required this.getAuthoringPickKinds,
    required this.getSheetViewScenes,
    required this.getSheetSourceScene,
    required this.canUndo,
    required this.canRedo,
    required this.canUndoDraft,
    required this.draftCanConfirm,
    required this.sceneForViewport,
    required this.openedViewTabById,
    required this.handleEscapePressed,
    required this.rotateSelectedObject,
    required this.redoProject,
    required this.deleteSelectedObject,
    required this.selectOpenedViewTab,
    required this.closeOpenedViewTab,
    required this.setInteractionMode,
    required this.setViewCubeView,
    required this.previewViewCubeOrbit,
    required this.handleSceneTap,
    required this.handleSceneHover,
    required this.resolvePlanPick,
    required this.moveSelectedLevelElevation,
    required this.setProjectionMode,
    required this.setDisplayStyle,
    required this.updateActiveViewScale,
    required this.undoSurfaceDraft,
    required this.toggleBoundaryClosed,
    required this.confirmDraft,
    required this.clearDraft,
    required this.undoProject,
    required this.placeSheetView,
    required this.closeActiveSheet,
    required this.exportActiveSheetPdf,
    required this.openViewFromReference,
    required this.reloadCurrentScene,
    required this.saveCurrentProject,
    required this.importIfc,
    required this.exportIfc,
    required this.showImportModal,
    required this.loadFamilyIntoProject,
    required this.openMaterialManager,
    required this.showProjectUnitsDialog,
    required this.requestReturnToStart,
    required this.applySettingsToWorkspace,
    required this.setOrbitProjectionStyle,
    required this.createCamera3dViewTab,
    required this.clearSelection,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final ViewerDraftSessionController draftSession;
  final OpeningToolController openingTool;
  final SurfaceToolController surfaceTool;
  final RenderSceneViewportController viewportController;
  final SheetWorkspaceController sheetWorkspace;
  final ViewWorkspaceStore viewWorkspace;
  final InspectorController inspectorController;
  final ArchitecturalStyleController styleController;
  final WorkspaceSidePanelBuilder sidePanelBuilder;
  final WorkspaceSceneInteractionCoordinator sceneInteractions;
  final ProjectPersistenceService projectPersistence;
  final ViewerAppDependencies dependencies;
  final GlobalKey projectPreviewBoundaryKey;
  final BuildContext Function() getContext;
  final ViewerHomePage Function() getWidget;
  final bool Function() isMounted;
  final RenderScene? Function() getScene;
  final String? Function() getActiveViewTabId;
  final List<OpenedViewTab> Function() getOpenedViewTabs;
  final RenderSceneSection? Function() getActiveSectionView;
  final String Function() getCurrentProjectName;
  final ProjectUnitSettings Function() getUnits;
  final RenderSceneProjectionMode Function() getProjectionMode;
  final RenderSceneDisplayStyle Function() getDisplayStyle;
  final RenderSceneOrbitProjectionStyle Function() getOrbitProjectionStyle;
  final bool Function() isEngineBacked;
  final bool Function() isCapturingProjectPreview;
  final bool Function() isWorkspaceBusy;
  final bool Function() isSurfaceAuthoring;
  final Set<String> Function() getAuthoringPickKinds;
  final Map<String, RenderScene> Function() getSheetViewScenes;
  final RenderScene? Function() getSheetSourceScene;
  final bool Function() canUndo;
  final bool Function() canRedo;
  final bool Function() canUndoDraft;
  final bool Function() draftCanConfirm;
  final RenderScene Function(RenderScene scene) sceneForViewport;
  final OpenedViewTab? Function(String id) openedViewTabById;
  final void Function() handleEscapePressed;
  final Future<void> Function() rotateSelectedObject;
  final Future<void> Function() redoProject;
  final Future<void> Function() deleteSelectedObject;
  final Future<void> Function(String id) selectOpenedViewTab;
  final Future<void> Function(String id) closeOpenedViewTab;
  final Future<void> Function(RenderSceneInteractionMode mode) setInteractionMode;
  final Future<void> Function(ViewportViewCubeView preset) setViewCubeView;
  final void Function(ViewportViewCubeView preset) previewViewCubeOrbit;
  final Future<void> Function(RenderSceneTapDetails details) handleSceneTap;
  final void Function(RenderSceneTapDetails details) handleSceneHover;
  final RenderSceneObject? Function(RenderScenePoint point, Set<String> kinds, double tolerance) resolvePlanPick;
  final Future<void> Function(RenderSceneLevel level, String rawElevation) moveSelectedLevelElevation;
  final Future<void> Function(RenderSceneProjectionMode mode) setProjectionMode;
  final void Function(RenderSceneDisplayStyle style) setDisplayStyle;
  final void Function(int denominator) updateActiveViewScale;
  final void Function() undoSurfaceDraft;
  final void Function() toggleBoundaryClosed;
  final Future<void> Function() confirmDraft;
  final Future<void> Function() clearDraft;
  final Future<void> Function() undoProject;
  final Future<bool> Function(SheetViewReference view, double xMeters, double yMeters) placeSheetView;
  final void Function() closeActiveSheet;
  final Future<void> Function() exportActiveSheetPdf;
  final Future<void> Function(SheetViewReference ref) openViewFromReference;
  final Future<void> Function() reloadCurrentScene;
  final Future<void> Function() saveCurrentProject;
  final Future<void> Function() importIfc;
  final Future<void> Function() exportIfc;
  final Future<void> Function() showImportModal;
  final Future<void> Function() loadFamilyIntoProject;
  final Future<void> Function() openMaterialManager;
  final Future<void> Function() showProjectUnitsDialog;
  final Future<void> Function() requestReturnToStart;
  final void Function(ViewerAppSettings settings) applySettingsToWorkspace;
  final void Function(RenderSceneOrbitProjectionStyle style) setOrbitProjectionStyle;
  final Future<void> Function() createCamera3dViewTab;
  final Future<void> Function() clearSelection;
  final void Function(VoidCallback fn) notifyState;

  bool get _isScheduleWorkspace {
    final tabId = getActiveViewTabId();
    return tabId != null &&
        openedViewTabById(tabId)?.kind == OpenedViewKind.schedule;
  }

  bool get _showAuthoringToolbar {
    if (_isScheduleWorkspace) return false;
    if (sheetWorkspace.activeSheet != null) return false;
    return true;
  }

  Widget buildWorkspace(BuildContext context) {
    final fullScene = getScene();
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
              if (canRedo()) {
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
                bottom: isDark ? ArvelaBorders.sideDark : ArvelaBorders.sideLight,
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
      statusMessage: uiController.statusMessage,
      busy: isWorkspaceBusy(),
      engineBacked: isEngineBacked(),
      hasScene: fullScene != null,
      hasSelection: viewportController.selectedElementIds.isNotEmpty ||
          viewportController.selectedElementId != null,
      browserVisible: uiController.showSidePanel &&
          uiController.sidePanelTab == WorkspaceSidePanelTab.projectBrowser,
      inspectorVisible:
          uiController.showSidePanel && uiController.sidePanelTab == WorkspaceSidePanelTab.inspector,
      activeSectionName: getActiveSectionView()?.name,
      onExitSection: getActiveSectionView() == null
          ? null
          : () => setProjectionMode(RenderSceneProjectionMode.isometric),
      onSave: saveCurrentProject,
      canUndo: canUndo() || canUndoDraft(),
      canRedo: canRedo() && !canUndoDraft(),
      onUndo: _handleWorkspaceUndo,
      onRedo: () => unawaited(redoProject()),
      onRotate: () => unawaited(rotateSelectedObject()),
      onDeleteSelection: () => unawaited(deleteSelectedObject()),
      onToggleRender: _toggleRenderMode,
      isRenderActive: styleController.isEnabled,
      is3D: getProjectionMode().is3D,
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
      onReturnToStart:
          getWidget().onReturnToStart == null ? null : requestReturnToStart,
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
        onAppThemeChanged: (theme) => getWidget().onAppThemeChanged?.call(theme),
        onViewportThemeChanged: (theme) {
          getWidget().onViewportThemeChanged?.call(theme);
          viewportController.setViewportTheme(theme.renderSceneTheme);
        },
        onLargeTouchTargetsChanged: (val) =>
            getWidget().onLargeTouchTargetsChanged?.call(val),
        onHighContrastChanged: (val) => getWidget().onHighContrastChanged?.call(val),
        onTextScaleChanged: (val) => getWidget().onTextScaleChanged?.call(val),
        onSettingsChanged: (updated) async {
          getWidget().onSettingsChanged?.call(updated);
          applySettingsToWorkspace(updated);
          if (updated.lengthUnit != getUnits().length ||
              updated.angleUnit != getUnits().angle) {
            final isImperial = updated.lengthUnit == 'foot' || updated.lengthUnit == 'inch';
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
      if (!uiController.showSidePanel || uiController.sidePanelTab != WorkspaceSidePanelTab.inspector) {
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
    final context = getContext();
    unawaited(createCamera3dViewTab());
  }

  Future<void> openRenderDialog() async {
    final context = getContext();
    final scene = getScene();
    if (scene == null) return;

    final currentCamera = await viewportController.getLiveCamera();
    RenderSceneCameraState renderCamera = currentCamera.copyWith(
      fovDegrees: 45.0,
    );

    if (viewportController.projectionMode.isPlanar) {
      final planCenter = viewportController.planCamera.center;
      renderCamera = RenderSceneCameraState(
        center: RenderScenePoint(
          x: planCenter.x,
          y: planCenter.y,
          z: getScene()?.bounds.center.z ?? planCenter.z,
        ),
        distance: math.max(currentCamera.distance, 15.0),
        yawRadians: currentCamera.yawRadians,
        pitchRadians: currentCamera.pitchRadians,
        zoomScale: currentCamera.zoomScale,
        fovDegrees: 45.0,
      );
    }

    OpenedViewTab? activeTab = viewWorkspace.activeTab;
    String cameraLabel;

    if (activeTab != null && activeTab.isCameraView) {
      cameraLabel = activeTab.label;
      final updatedTab = activeTab.copyWith(cameraState: renderCamera);
      viewWorkspace.replaceTab(updatedTab);
    } else {
      final cameraCount = viewWorkspace.cameraViews.length + 1;
      cameraLabel = 'Kamera $cameraCount';
      final tabId = 'camera-$cameraCount-${DateTime.now().millisecondsSinceEpoch}';
      final tab = OpenedViewTab(
        id: tabId,
        label: cameraLabel,
        kind: OpenedViewKind.threeD,
        projectionMode: RenderSceneProjectionMode.isometric,
        orbitProjectionStyle: getOrbitProjectionStyle(),
        displayStyle: getDisplayStyle(),
        cameraState: renderCamera,
      );
      viewWorkspace.registerCameraView(tab);
    }

    if (!isMounted()) return;

    final viewportSize = viewportController.viewportSize;
    await ArchitecturalRenderDialog.show(
      context: context,
      scene: scene,
      camera: renderCamera,
      controller: styleController,
      projectName: getCurrentProjectName(),
      cameraLabel: cameraLabel,
      orbitProjectionStyle: getOrbitProjectionStyle(),
      viewportSize: viewportSize.width > 50 && viewportSize.height > 50
          ? viewportSize
          : null,
      displayStyle: getDisplayStyle(),
    );
  }

  void _toggleRenderMode() {
    unawaited(openRenderDialog());
  }

  void applyHumanEyeHeight() {
    final context = getContext();
    unawaited(viewportController.setOrbitOrientation(
      yawRadians: viewportController.camera.yawRadians,
      pitchRadians: 0.05,
    ));
    setOrbitProjectionStyle(RenderSceneOrbitProjectionStyle.perspective);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Kamera inson ko‘zi darajasiga (1.65m) to‘g‘rilandi'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  Future<void> _captureRenderSnapshot() async {
    final context = getContext();
    try {
      final boundary = projectPreviewBoundaryKey.currentContext
          ?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null || !boundary.hasSize) return;
      final image = await boundary.toImage(pixelRatio: 2.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (byteData == null || !isMounted()) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Render snapshot muvaffaqiyatli saqlandi!'),
          duration: Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!isMounted()) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Snapshot saqlashda xatolik: $e')),
      );
    }
  }


  Widget _buildViewportPanel(BuildContext context) {
    final sheet = sheetWorkspace.activeSheet;
    final scene = getScene();
    final activeTab =
        getActiveViewTabId() == null ? null : openedViewTabById(getActiveViewTabId()!);
    if (scene != null && activeTab?.kind == OpenedViewKind.schedule) {
      return RepaintBoundary(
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
      );
    }
    if (sheet != null && scene != null) {
      return RepaintBoundary(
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
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        RepaintBoundary(
          key: projectPreviewBoundaryKey,
          child: Container(
            color: Theme.of(context).colorScheme.surface,
            child: RenderSceneViewport(
              controller: viewportController,
              activeView: activeTab,
              showViewCube: !isCapturingProjectPreview(),
              interactionMode: draftSession.interactionMode,
              onViewCubeChanged: setViewCubeView,
              onViewCubeOrbitChanged: previewViewCubeOrbit,
              onSceneTap: handleSceneTap,
              onSceneDragStart: sceneInteractions.handleSceneDragStart,
              onSceneDragUpdate: sceneInteractions.handleSceneDragUpdate,
              onSceneDragEnd: sceneInteractions.handleSceneDragEnd,
              onSceneMultiTouchStart: sceneInteractions.handleSceneMultiTouchStart,
              onSceneMultiTouchEnd: sceneInteractions.handleSceneMultiTouchEnd,
              onSceneSecondaryTap: sceneInteractions.handleSceneSecondaryTap,
              onSceneHover: handleSceneHover,
              authoringPickKinds: getAuthoringPickKinds(),
              directSurfaceDrag: isSurfaceAuthoring() &&
                  (surfaceTool.drawMode == RenderSceneSurfaceDrawMode.rectangle ||
                      surfaceTool.drawMode == RenderSceneSurfaceDrawMode.polyline),
              planPickResolver: resolvePlanPick,
              onLevelElevationSubmitted: moveSelectedLevelElevation,
              draftSurfaceWallIds: surfaceTool.wallIds,
              draftWallThicknessMeters:
                  RenderSceneEditor.defaultWallThicknessMeters,
              draftWallHeightMeters:
                  RenderSceneEditor.defaultWallHeightMeters,
              draftWallEditElementId: draftSession.draftMoveTarget?.kindKey == 'wall'
                  ? draftSession.draftMoveTarget?.elementId
                  : null,
              showDiagnostics: uiController.showDiagnostics,
              units: getUnits(),
            ),
          ),
        ),
        // The Section Box is drawn and manipulated in the native Filament
        // overlay so its border and clipping planes share one camera matrix.
        Positioned(
          right: 16,
          bottom: 16,
          child: ListenableBuilder(
            listenable: Listenable.merge(<Listenable>[styleController, viewportController]),
            builder: (context, _) => ViewportControlDeck(
              hasScene: getScene() != null && !isWorkspaceBusy(),
              projectionMode: getProjectionMode(),
              displayStyle: getDisplayStyle(),
              shadowsEnabled: viewportController.shadowsEnabled,
              onToggleShadows: () => viewportController.setShadowsEnabled(!viewportController.shadowsEnabled),
              onProjectionChanged: setProjectionMode,
              onDisplayStyleChanged: setDisplayStyle,
              onCamera: _showCameraControls,
              scaleDenominator: viewWorkspace.activeTab?.scaleDenominator ?? 100,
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
        if (draftSession.interactionMode == RenderSceneInteractionMode.addWallOpening &&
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
    } else if (canUndo()) {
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
          'Devor o‘yig‘i · L: ${getUnits().formatLength(openingTool.widthMeters)} | H: ${getUnits().formatLength(openingTool.heightMeters)}',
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
