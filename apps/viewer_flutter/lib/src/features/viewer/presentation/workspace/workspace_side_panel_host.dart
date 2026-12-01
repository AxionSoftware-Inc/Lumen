import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../app/settings/app_settings_store.dart';
import '../../../../core/application/engine/viewer_engine_contracts.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../authoring/application/authoring_command_service.dart';
import '../../../authoring/presentation/tools/level_tool_controller.dart';
import '../../../authoring/presentation/tools/opening_tool_controller.dart';
import '../../../authoring/presentation/tools/stair_tool_controller.dart';
import '../../../authoring/presentation/tools/surface_tool_controller.dart';
import '../../../authoring/presentation/tools/trim_extend_tool_controller.dart';
import '../../../authoring/presentation/tools/wall_tool_controller.dart';
import '../../../authoring/presentation/viewer_draft_session_controller.dart';
import '../../../documentation/application/document_models.dart';
import '../../../documentation/presentation/sheet_workspace_controller.dart';
import '../../../elements/domain/types/opening_type_catalog.dart';
import '../../../elements/presentation/inspector_controller.dart';
import '../../../elements/presentation/property_editor/property_editor.dart';
import '../../../families/application/library/family_asset_repository.dart';
import '../../../families/application/family_command_service.dart';
import '../../../projects/presentation/browser/project_browser_panel.dart';
import '../../../projects/presentation/browser/project_browser_views.dart';
import '../../../schedules/domain/project_schedule_kind.dart';
import '../../../../plugins/object_pattern_style/object_pattern_style_plugin.dart';
import '../../application/workspace/opened_view_tab.dart';
import '../../application/workspace/view_workspace_store.dart';
import '../inspector/draft_editor_card.dart';
import '../inspector/inspector_info_widgets.dart';
import '../viewport/render_scene_viewport_controller.dart';
import '../viewport/render_scene_viewport_types.dart';
import 'viewer_workspace_ui_controller.dart';
import 'workspace_coordinator_bundle.dart';
import 'workspace_runtime_context.dart';
import 'workspace_session_state.dart';
import 'viewport_settings_inspector_card.dart';
import 'workspace_chrome.dart';

/// Right-hand workspace side panel hosting the Project Browser and Inspector
/// tabs with swipe-to-switch support.
class WorkspaceSidePanelHost extends StatelessWidget {
  const WorkspaceSidePanelHost({
    super.key,
    required this.activeTab,
    required this.onTabChanged,
    required this.projectBrowserBuilder,
    required this.inspectorBuilder,
  });

  final WorkspaceSidePanelTab activeTab;
  final ValueChanged<WorkspaceSidePanelTab> onTabChanged;
  final WidgetBuilder projectBrowserBuilder;
  final WidgetBuilder inspectorBuilder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 340,
      child: Container(
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          border: Border(
            left: BorderSide(color: theme.colorScheme.outlineVariant),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            WorkspaceSidePanelTabs(
              activeTab: activeTab,
              onChanged: onTabChanged,
            ),
            const Divider(height: 1),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragEnd: (details) {
                  final velocity = details.primaryVelocity ?? 0.0;
                  if (velocity.abs() < 180) return;
                  final next = velocity < 0
                      ? WorkspaceSidePanelTab.inspector
                      : WorkspaceSidePanelTab.projectBrowser;
                  if (next != activeTab) onTabChanged(next);
                },
                child: switch (activeTab) {
                  WorkspaceSidePanelTab.projectBrowser =>
                    projectBrowserBuilder(context),
                  WorkspaceSidePanelTab.inspector =>
                    inspectorBuilder(context),
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Inspector list host displaying either the active authoring draft card or
/// the context-sensitive property editor / viewport settings card.
class WorkspaceInspectorScrollHost extends StatelessWidget {
  const WorkspaceInspectorScrollHost({
    super.key,
    required this.scene,
    required this.children,
  });

  final RenderScene? scene;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (scene == null) {
      return const EmptyPanelMessage(
        icon: Icons.info_outline,
        title: 'No scene',
        message: 'Load a scene to inspect diagnostics.',
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
      children: children,
    );
  }
}

/// Builds the full side-panel tree (Project Browser + Inspector) outside
/// `_ViewerHomePageState`.
class WorkspaceSidePanelBuilder {
  const WorkspaceSidePanelBuilder({
    required this.runtime,
    required this.bundle,
  });

  final WorkspaceRuntimeContext runtime;
  final WorkspaceCoordinatorBundle bundle;

  ViewerWorkspaceUiController get uiController => runtime.uiController;
  WorkspaceSessionState get sessionState => runtime.sessionState;
  ViewerDraftSessionController get draftSession => runtime.draftSession;
  WallToolController get wallTool => runtime.wallTool;
  LevelToolController get levelTool => runtime.levelTool;
  OpeningToolController get openingTool => runtime.openingTool;
  SurfaceToolController get surfaceTool => runtime.surfaceTool;
  StairToolController get stairTool => runtime.stairTool;
  TrimExtendToolController get trimTool => runtime.trimTool;
  SheetWorkspaceController get sheetWorkspace => runtime.sheetWorkspace;
  ViewWorkspaceStore get viewWorkspace => runtime.viewWorkspace;
  RenderSceneViewportController get viewportController =>
      runtime.viewportController;
  AuthoringCommandService get authoringCommands => bundle.authoringCommands;
  FamilyCommandService get familyCommands => bundle.familyCommands;
  FamilyAssetRepository get familyAssets => runtime.dependencies.familyAssets;
  ObjectStyleRegistry get objectStyleRegistry => runtime.objectStyleRegistry;
  void Function(VoidCallback fn) get notifyState => runtime.notifyState;
  List<String> availableKinds(RenderScene? scene) =>
      bundle.authoringStateCoordinator.availableKinds(scene);
  RenderSceneLevel? activeLevel(RenderScene scene) =>
      bundle.viewStateCoordinator.policy.activeLevel(scene);
  bool draftCanConfirm() => bundle.draftConfirmCoordinator.canConfirm;
  void onSelectSidePanelTab(WorkspaceSidePanelTab tab) =>
      bundle.layoutBuilder.selectSidePanelTab(tab);
  Future<bool> onPlaceSheetView(
    SheetViewReference view,
    double xMeters,
    double yMeters,
  ) =>
      bundle.projectViewsCoordinator.placeSheetView(view, xMeters, yMeters);
  void onCreateSheet() => bundle.projectViewsCoordinator.createSheet();
  Future<void> onVisibleKindsChanged(Set<String> kinds) =>
      bundle.authoringStateCoordinator.setVisibleKinds(kinds);
  Future<void> onOpen3d() => bundle.projectViewsCoordinator.open3dViewTab();
  Future<void> onOpenFloorPlan(int levelId) =>
      bundle.projectViewsCoordinator.openFloorPlanViewTab(levelId);
  Future<void> onOpenElevation(RenderSceneProjectionMode mode) =>
      bundle.projectViewsCoordinator.openElevationViewTab(mode);
  Future<void> onOpenSection(RenderSceneSection section) =>
      bundle.projectViewsCoordinator.openSectionViewTab(section);
  Future<void> onCreateSection() =>
      bundle.sectionController.startSectionDrafting();
  Future<void> onDeleteSection(RenderSceneSection section) =>
      bundle.sectionController.deleteSection(runtime.getContext(), section);
  Future<void> onCreateCamera() =>
      bundle.projectViewsCoordinator.createCamera3dViewTab();
  Future<void> onOpenViewTab(OpenedViewTab tab) =>
      bundle.projectViewsCoordinator.openViewTab(tab);
  Future<void> onOpenRenderDialog() => bundle.layoutBuilder.openRenderDialog();
  Future<void> onDeleteCameraView(String id) =>
      bundle.projectViewsCoordinator.deleteCameraView(id);
  Future<void> onOpenSheet(String id) =>
      bundle.projectViewsCoordinator.openSheetViewTab(id);
  void onDeleteSheet(String id) =>
      bundle.projectViewsCoordinator.deleteSheet(id);
  void onDuplicateSheet(String id) =>
      bundle.projectViewsCoordinator.duplicateSheet(id);
  Future<void> onOpenSchedule(ProjectScheduleKind kind) =>
      bundle.projectViewsCoordinator.openScheduleViewTab(kind);
  Future<void> onLoadInterior({bool background = false}) =>
      bundle.stagedLoadingCoordinator
          .loadInteriorProjectDetails(background: background);
  Future<void> onSetPlanViewRangeMeters(double value) =>
      bundle.sectionController.setPlanViewRangeMeters(value);
  Future<void> onApplyEngineSceneResult(
    RenderSceneLoadResult result, {
    required String message,
    int? revealElementId,
    int? selectElementId,
  }) =>
      bundle.authoringStateCoordinator.applyEngineSceneResult(
        result,
        message: message,
        revealElementId: revealElementId,
        selectElementId: selectElementId,
      );
  Future<void> onClearSelection() =>
      bundle.authoringStateCoordinator.clearSelection();
  void onCopySelectedElements() =>
      bundle.viewCommandsController.copySelectedElements();
  void onSelectElementsByKind(String kind) =>
      bundle.viewCommandsController.selectElementsByKind(kind);
  void onShowSelectByCategoryDialog() =>
      bundle.viewCommandsController.showSelectByCategoryDialog();
  void onStartEditingSurfaceBoundary(RenderSceneObject target) =>
      bundle.surfaceEditingHandler.startEditingSurfaceBoundary(target);
  void onStartWallOpeningAuthoring(RenderSceneObject wall) =>
      bundle.surfaceEditingHandler.startWallOpeningAuthoring(wall);
  void onSetOrbitProjectionStyle(RenderSceneOrbitProjectionStyle style) =>
      bundle.viewCommandsController.setOrbitProjectionStyle(style);
  void onFitCamera() => bundle.viewCommandsController.fitCamera();
  void onShowSectionBoxDialog() =>
      bundle.viewCommandsController.showSectionBoxDialog();
  void onApplyHumanEyeHeight() =>
      bundle.layoutBuilder.applyHumanEyeHeight();
  void onSetDisplayStyle(RenderSceneDisplayStyle style) =>
      bundle.viewCommandsController.setDisplayStyle(style);
  void onSyncOpeningDraft() =>
      bundle.surfaceEditingHandler.syncOpeningDraft();
  void onSetSurfaceDrawMode(RenderSceneSurfaceDrawMode mode) =>
      bundle.authoringStateCoordinator.setSurfaceDrawMode(mode);
  void onUndoSurfaceDraft() =>
      bundle.authoringStateCoordinator.undoSurfaceDraft();
  void onToggleBoundaryClosed() =>
      bundle.authoringStateCoordinator.toggleBoundaryClosed();
  Future<void> onRepairWallJoins() =>
      bundle.surfaceEditingHandler.repairWallJoins();
  Future<void> onSetInteractionMode(RenderSceneInteractionMode mode) =>
      bundle.authoringStateCoordinator.setInteractionMode(mode);
  Future<void> onSetWallDrawMode(WallDrawMode mode) =>
      bundle.authoringStateCoordinator.setWallDrawMode(mode);
  Future<void> onConfirmDraft() =>
      bundle.draftConfirmCoordinator.confirmDraft();
  Future<void> onCancelDraft() => bundle.draftConfirmCoordinator.cancelDraft();

  Widget buildSidePanel({
    required BuildContext context,
    required RenderScene? scene,
    required InspectorTarget inspectorTarget,
  }) {
    return WorkspaceSidePanelHost(
      activeTab: uiController.sidePanelTab,
      onTabChanged: onSelectSidePanelTab,
      projectBrowserBuilder: (ctx) => _buildProjectBrowserPanel(ctx, scene),
      inspectorBuilder: (ctx) => _buildInspectorPanel(
        context: ctx,
        scene: scene,
        inspectorTarget: inspectorTarget,
      ),
    );
  }

  Widget _buildProjectBrowserPanel(
    BuildContext context,
    RenderScene? scene,
  ) {
    return ProjectBrowserPanel(
      scene: scene,
      availableKinds: availableKinds(scene),
      visibleKinds: sessionState.visibleKinds,
      activeViewTabId: viewWorkspace.activeTabId,
      sheets: sheetWorkspace.sheets,
      activeSheetId: sheetWorkspace.activeSheetId,
      onPlaceViewOnActiveSheet: sheetWorkspace.activeSheetId == null
          ? null
          : (view) async {
              final slot = sheetWorkspace.calculateOptimalPlacementSlot();
              await onPlaceSheetView(view, slot.$1, slot.$2);
            },
      onCreateSheet: onCreateSheet,
      onClose: () => notifyState(() => uiController.showSidePanel = false),
      onVisibleKindsChanged: onVisibleKindsChanged,
      onOpen3d: onOpen3d,
      onOpenFloorPlan: onOpenFloorPlan,
      onOpenElevation: onOpenElevation,
      onOpenSection: onOpenSection,
      onCreateSection: onCreateSection,
      onDeleteSection: onDeleteSection,
      cameraViews: viewWorkspace.cameraViews,
      onCreateCamera: onCreateCamera,
      onOpenCamera: (cam) => unawaited(onOpenViewTab(cam)),
      onRenderCamera: (cam) async {
        await onOpenViewTab(cam);
        await onOpenRenderDialog();
      },
      onDeleteCamera: (cam) => unawaited(onDeleteCameraView(cam.id)),
      viewPresentationById: Map<String, OpenedViewTab>.unmodifiable(
        viewWorkspace.savedPresentations,
      ),
      onOpenSheet: onOpenSheet,
      onDeleteSheet: onDeleteSheet,
      onDuplicateSheet: onDuplicateSheet,
      onOpenSchedule: (kind) => unawaited(onOpenSchedule(kind)),
      showDeferredInteriorAction: sessionState.hasDeferredProjectDetails,
      onLoadInterior: onLoadInterior,
    );
  }

  Widget _buildInspectorPanel({
    required BuildContext context,
    required RenderScene? scene,
    required InspectorTarget inspectorTarget,
  }) {
    final mode = draftSession.interactionMode;
    final units = sessionState.units;
    final projectionMode = sessionState.projectionMode;
    return WorkspaceInspectorScrollHost(
      scene: scene,
      children: scene == null
          ? const <Widget>[]
          : <Widget>[
              if (mode != RenderSceneInteractionMode.select)
                DraftEditorCard(
                  interactionMode: mode,
                  units: units,
                  draftWallStart: mode == RenderSceneInteractionMode.addWall
                      ? wallTool.start
                      : mode == RenderSceneInteractionMode.addLevel
                          ? levelTool.start
                          : draftSession.draftWallStart,
                  draftWallEnd: mode == RenderSceneInteractionMode.addWall
                      ? wallTool.end
                      : mode == RenderSceneInteractionMode.addLevel
                          ? levelTool.end
                          : draftSession.draftWallEnd,
                  wallArcStart: mode == RenderSceneInteractionMode.addWall
                      ? wallTool.arcStart
                      : null,
                  wallArcEnd: mode == RenderSceneInteractionMode.addWall
                      ? wallTool.arcEnd
                      : null,
                  wallArcControl: mode == RenderSceneInteractionMode.addWall
                      ? wallTool.arcControl
                      : null,
                  draftSurfaceStart: surfaceTool.start,
                  draftSurfaceEnd: surfaceTool.end,
                  draftSurfacePointCount: surfaceTool.points.length,
                  draftSurfaceWallCount: surfaceTool.wallIds.length,
                  draftSurfaceThicknessMeters: surfaceTool.thicknessMeters,
                  draftSurfaceHeightMeters:
                      mode == RenderSceneInteractionMode.addCeiling
                          ? surfaceTool.ceilingOffsetMeters
                          : surfaceTool.heightMeters,
                  draftStairWidthMeters: stairTool.widthMeters,
                  draftStairLandingDepthMeters: stairTool.landingDepthMeters,
                  stairLayoutKind: stairTool.layoutKind,
                  stairHeightMode: stairTool.heightMode,
                  stairStepCount: stairTool.stepCount,
                  stairRailingEnabled: stairTool.railingEnabled,
                  stairLevels: scene.levels,
                  stairBaseLevelId: stairTool.baseLevelId,
                  stairTopLevelId: stairTool.topLevelId,
                  draftFloorTopElevationMeters: surfaceTool.floorTopMeters,
                  surfaceDrawMode: surfaceTool.drawMode,
                  surfaceControlsEnabled: !uiController.workspaceBusy,
                  canSurfaceUndo: surfaceTool.canUndo,
                  canCloseSurfaceBoundary: surfaceTool.points.length >= 3,
                  surfaceBoundaryClosed: surfaceTool.boundaryClosed,
                  wallDrawMode: wallTool.drawMode,
                  wallTypes: scene.wallTypes,
                  wallTypeId: wallTool.wallTypeId,
                  floorTypes: scene.floorTypes,
                  floorAssemblyId: surfaceTool.floorAssemblyId,
                  roofTypes: scene.roofTypes,
                  roofAssemblyId: surfaceTool.roofAssemblyId,
                  roofType: surfaceTool.roofType,
                  roofSlopeDegrees: surfaceTool.roofSlopeDegrees,
                  roofOverhangMeters: surfaceTool.roofOverhangMeters,
                  levels: scene.levels,
                  roofLevelId: surfaceTool.roofLevelId,
                  draftHostWall: openingTool.hostWall,
                  openingKind: mode == RenderSceneInteractionMode.addWallOpening
                      ? 'opening'
                      : (mode == RenderSceneInteractionMode.addWindow ||
                              (mode == RenderSceneInteractionMode.moveOpening &&
                                  draftSession.draftMoveTarget?.kindKey ==
                                      'window')
                          ? 'window'
                          : 'door'),
                  openingWidthMeters: openingTool.widthMeters,
                  openingHeightMeters: openingTool.heightMeters,
                  openingSillHeightMeters: openingTool.sillHeightMeters,
                  onOpeningWidthChanged: (value) {
                    notifyState(() => openingTool.setWidth(value));
                    onSyncOpeningDraft();
                  },
                  onOpeningHeightChanged: (value) {
                    notifyState(() => openingTool.setHeight(value));
                    onSyncOpeningDraft();
                  },
                  onOpeningSillHeightChanged: (value) {
                    notifyState(() => openingTool.setSillHeight(value));
                    onSyncOpeningDraft();
                  },
                  cameraEyeOffsetMeters:
                      draftSession.draftCameraEyeOffsetMeters,
                  cameraTargetOffsetMeters:
                      draftSession.draftCameraTargetOffsetMeters,
                  cameraFovDegrees: draftSession.draftCameraFovDegrees,
                  onCameraEyeOffsetChanged: (value) {
                    notifyState(
                        () => draftSession.draftCameraEyeOffsetMeters = value);
                  },
                  onCameraTargetOffsetChanged: (value) {
                    notifyState(() =>
                        draftSession.draftCameraTargetOffsetMeters = value);
                  },
                  onCameraFovChanged: (value) {
                    notifyState(
                        () => draftSession.draftCameraFovDegrees = value);
                    final eye = draftSession.draftCameraEye;
                    final target = draftSession.draftCameraTarget;
                    if (eye != null && target != null) {
                      viewportController.setCameraDraft(
                        RenderSceneCameraDraft(
                          eye: eye,
                          target: target,
                          fovDegrees: value,
                        ),
                      );
                    }
                  },
                  trimFirstWall: trimTool.first,
                  trimSecondWall: trimTool.second,
                  trimPreview: trimTool.preview,
                  canConfirm: draftCanConfirm(),
                  onOpeningPresetChanged: (preset) {
                    notifyState(() {
                      openingTool.setWidth(preset.widthMeters);
                      openingTool.setHeight(preset.heightMeters);
                      openingTool.setSillHeight(preset.sillHeightMeters);
                    });
                    onSyncOpeningDraft();
                  },
                  onSurfaceThicknessChanged: (value) {
                    notifyState(() => surfaceTool.thicknessMeters = value);
                  },
                  onSurfaceHeightChanged: (value) {
                    notifyState(() {
                      if (mode == RenderSceneInteractionMode.addCeiling) {
                        surfaceTool.ceilingOffsetMeters = value;
                      } else {
                        surfaceTool.heightMeters = value;
                      }
                    });
                  },
                  onFloorTopElevationChanged: (value) {
                    notifyState(() => surfaceTool.floorTopMeters = value);
                  },
                  onSurfaceDrawModeChanged: onSetSurfaceDrawMode,
                  onSurfaceUndo: onUndoSurfaceDraft,
                  onSurfaceToggleBoundaryClosed: onToggleBoundaryClosed,
                  onSurfaceRepairJoins: () => unawaited(onRepairWallJoins()),
                  onSurfaceTrimExtend: () =>
                      onSetInteractionMode(RenderSceneInteractionMode.trimExtend),
                  onWallDrawModeChanged: (value) =>
                      unawaited(onSetWallDrawMode(value)),
                  onWallTypeChanged: (value) =>
                      notifyState(() => wallTool.wallTypeId = value),
                  onFloorAssemblyChanged: (value) =>
                      notifyState(() => surfaceTool.floorAssemblyId = value),
                  onRoofAssemblyChanged: (value) =>
                      notifyState(() => surfaceTool.roofAssemblyId = value),
                  onRoofTypeChanged: (value) =>
                      notifyState(() => surfaceTool.roofType = value),
                  onRoofSlopeChanged: (value) =>
                      notifyState(() => surfaceTool.roofSlopeDegrees = value),
                  onRoofOverhangChanged: (value) =>
                      notifyState(() => surfaceTool.roofOverhangMeters = value),
                  onRoofLevelChanged: (value) =>
                      notifyState(() => surfaceTool.roofLevelId = value),
                  onStairWidthChanged: (value) =>
                      notifyState(() => stairTool.setWidth(value)),
                  onStairLandingDepthChanged: (value) =>
                      notifyState(() => stairTool.setLandingDepth(value)),
                  onStairLayoutChanged: (value) =>
                      notifyState(() => stairTool.setLayoutKind(value)),
                  onStairRailingChanged: (value) =>
                      notifyState(() => stairTool.setRailingEnabled(value)),
                  onStairBaseLevelChanged: (value) => notifyState(() {
                    stairTool.setBaseLevelId(value);
                    if (value == null) return;
                    final nextTop = scene.levels
                        .where(
                          (level) =>
                              level.elevationMeters >
                              (scene.levelById(value)?.elevationMeters ??
                                  double.infinity),
                        )
                        .toList()
                      ..sort(
                        (a, b) => a.elevationMeters.compareTo(b.elevationMeters),
                      );
                    stairTool.setTopLevelId(nextTop.firstOrNull?.levelId);
                  }),
                  onStairTopLevelChanged: (value) =>
                      notifyState(() => stairTool.setTopLevelId(value)),
                  onStairHeightModeChanged: (m) =>
                      notifyState(() => stairTool.setHeightMode(m)),
                  onStairStepCountChanged: (steps) =>
                      notifyState(() => stairTool.setStepCount(steps)),
                  stairFlipTurnDirection: stairTool.flipTurnDirection,
                  onStairFlipTurnDirectionChanged: (value) =>
                      notifyState(() => stairTool.setFlipTurnDirection(value)),
                  onConfirm: onConfirmDraft,
                  onCancel: onCancelDraft,
                  onResetMode: () =>
                      onSetInteractionMode(RenderSceneInteractionMode.select),
                ),
              if (mode == RenderSceneInteractionMode.select) ...<Widget>[
                if ((inspectorTarget.kind == InspectorTargetKind.object &&
                        inspectorTarget.object != null) ||
                    inspectorTarget.kind == InspectorTargetKind.multiple ||
                    inspectorTarget.kind == InspectorTargetKind.level)
                  PropertyEditor(
                    scene: scene,
                    target: inspectorTarget,
                    styleRegistry: objectStyleRegistry,
                    commands: authoringCommands,
                    familyCommands: familyCommands,
                    familyAssets: familyAssets,
                    units: units,
                    viewRangeMeters: sessionState.planViewRangeMeters,
                    onViewRangeChanged: onSetPlanViewRangeMeters,
                    showPlanViewRange:
                        projectionMode == RenderSceneProjectionMode.topDown,
                    activePlanLevel: activeLevel(scene),
                    onApplied: (result, message) =>
                        onApplyEngineSceneResult(result, message: message),
                    onClearSelection: onClearSelection,
                    onCopy: onCopySelectedElements,
                    onSelectKind: onSelectElementsByKind,
                    onOpenSelectCategory: onShowSelectByCategoryDialog,
                    onEditBoundary:
                        inspectorTarget.kind == InspectorTargetKind.object
                            ? onStartEditingSurfaceBoundary
                            : null,
                    onAddWallOpening:
                        inspectorTarget.kind == InspectorTargetKind.object
                            ? onStartWallOpeningAuthoring
                            : null,
                  )
                else
                  ViewportSettingsInspectorCard(
                    orbitProjectionStyle: sessionState.orbitProjectionStyle,
                    onOrbitProjectionStyleChanged: onSetOrbitProjectionStyle,
                    onFitCamera: onFitCamera,
                    hasSectionBox: viewportController.hasSectionBox,
                    onSectionBox: onShowSectionBoxDialog,
                    onOpenRender: onOpenRenderDialog,
                    onHumanEyeHeight: onApplyHumanEyeHeight,
                    displayStyle: sessionState.displayStyle,
                    onDisplayStyleChanged: onSetDisplayStyle,
                    activeCameraTab: viewWorkspace.activeTab?.isCameraView == true
                        ? viewWorkspace.activeTab
                        : null,
                    cameraViews: viewWorkspace.cameraViews,
                    cameraState: projectionMode ==
                            RenderSceneProjectionMode.isometric
                        ? viewportController.camera
                        : null,
                    activeLevelElevationMeters:
                        activeLevel(scene)?.elevationMeters ?? 0.0,
                    onPlaceCameraOnPlan: () => unawaited(
                      bundle.projectViewsCoordinator.startCameraPlacement(),
                    ),
                    onSaveCurrentCamera: () => unawaited(onCreateCamera()),
                    onSelectCamera: (cam) => unawaited(onOpenViewTab(cam)),
                    onRenameCamera: (id, newLabel) =>
                        bundle.projectViewsCoordinator.renameCameraView(
                      id,
                      newLabel,
                    ),
                    onUpdateCameraState: (next) => unawaited(
                      bundle.projectViewsCoordinator
                          .updateActiveCameraViewState(next),
                    ),
                    onReturnToStandard3D: () => unawaited(onOpen3d()),
                    settings: sessionState.settings,
                    onUpdateSettings: (next) {
                      runtime.applySettingsToWorkspace(next);
                      unawaited(ViewerAppSettingsStore.save(next));
                      runtime.notifyState(() {});
                    },
                  ),
              ],
            ],
    );
  }
}
