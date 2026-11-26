import 'dart:async';

import 'package:flutter/material.dart';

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
    required this.uiController,
    required this.draftSession,
    required this.wallTool,
    required this.levelTool,
    required this.openingTool,
    required this.surfaceTool,
    required this.stairTool,
    required this.trimTool,
    required this.sheetWorkspace,
    required this.viewWorkspace,
    required this.viewportController,
    required this.authoringCommands,
    required this.familyCommands,
    required this.familyAssets,
    required this.objectStyleRegistry,
    required this.getUnits,
    required this.getProjectionMode,
    required this.getOrbitProjectionStyle,
    required this.getDisplayStyle,
    required this.getPlanViewRangeMeters,
    required this.getVisibleKinds,
    required this.getActiveLevelId,
    required this.hasDeferredProjectDetails,
    required this.availableKinds,
    required this.activeLevel,
    required this.draftCanConfirm,
    required this.onSelectSidePanelTab,
    required this.onPlaceSheetView,
    required this.onCreateSheet,
    required this.onVisibleKindsChanged,
    required this.onOpen3d,
    required this.onOpenFloorPlan,
    required this.onOpenElevation,
    required this.onOpenSection,
    required this.onCreateSection,
    required this.onDeleteSection,
    required this.onCreateCamera,
    required this.onOpenViewTab,
    required this.onOpenRenderDialog,
    required this.onDeleteCameraView,
    required this.onOpenSheet,
    required this.onDeleteSheet,
    required this.onDuplicateSheet,
    required this.onOpenSchedule,
    required this.onLoadInterior,
    required this.onSetPlanViewRangeMeters,
    required this.onApplyEngineSceneResult,
    required this.onClearSelection,
    required this.onCopySelectedElements,
    required this.onSelectElementsByKind,
    required this.onShowSelectByCategoryDialog,
    required this.onStartEditingSurfaceBoundary,
    required this.onStartWallOpeningAuthoring,
    required this.onSetOrbitProjectionStyle,
    required this.onFitCamera,
    required this.onShowSectionBoxDialog,
    required this.onApplyHumanEyeHeight,
    required this.onSetDisplayStyle,
    required this.onSyncOpeningDraft,
    required this.onSetSurfaceDrawMode,
    required this.onUndoSurfaceDraft,
    required this.onToggleBoundaryClosed,
    required this.onRepairWallJoins,
    required this.onSetInteractionMode,
    required this.onSetWallDrawMode,
    required this.onConfirmDraft,
    required this.onCancelDraft,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final ViewerDraftSessionController draftSession;
  final WallToolController wallTool;
  final LevelToolController levelTool;
  final OpeningToolController openingTool;
  final SurfaceToolController surfaceTool;
  final StairToolController stairTool;
  final TrimExtendToolController trimTool;
  final SheetWorkspaceController sheetWorkspace;
  final ViewWorkspaceStore viewWorkspace;
  final RenderSceneViewportController viewportController;
  final AuthoringCommandService authoringCommands;
  final FamilyCommandService familyCommands;
  final FamilyAssetRepository familyAssets;
  final ObjectStyleRegistry objectStyleRegistry;
  final ProjectUnitSettings Function() getUnits;
  final RenderSceneProjectionMode Function() getProjectionMode;
  final RenderSceneOrbitProjectionStyle Function() getOrbitProjectionStyle;
  final RenderSceneDisplayStyle Function() getDisplayStyle;
  final double Function() getPlanViewRangeMeters;
  final Set<String> Function() getVisibleKinds;
  final int? Function() getActiveLevelId;
  final bool Function() hasDeferredProjectDetails;
  final List<String> Function(RenderScene? scene) availableKinds;
  final RenderSceneLevel? Function(RenderScene scene) activeLevel;
  final bool Function() draftCanConfirm;
  final ValueChanged<WorkspaceSidePanelTab> onSelectSidePanelTab;
  final Future<bool> Function(
    SheetViewReference view,
    double xMeters,
    double yMeters,
  ) onPlaceSheetView;
  final VoidCallback onCreateSheet;
  final Future<void> Function(Set<String> kinds) onVisibleKindsChanged;
  final Future<void> Function() onOpen3d;
  final Future<void> Function(int levelId) onOpenFloorPlan;
  final Future<void> Function(RenderSceneProjectionMode mode) onOpenElevation;
  final Future<void> Function(RenderSceneSection section) onOpenSection;
  final Future<void> Function() onCreateSection;
  final Future<void> Function(RenderSceneSection section) onDeleteSection;
  final Future<void> Function() onCreateCamera;
  final Future<void> Function(OpenedViewTab tab) onOpenViewTab;
  final Future<void> Function() onOpenRenderDialog;
  final Future<void> Function(String id) onDeleteCameraView;
  final Future<void> Function(String id) onOpenSheet;
  final void Function(String id) onDeleteSheet;
  final void Function(String id) onDuplicateSheet;
  final Future<void> Function(ProjectScheduleKind kind) onOpenSchedule;
  final Future<void> Function() onLoadInterior;
  final Future<void> Function(double value) onSetPlanViewRangeMeters;
  final Future<void> Function(
    RenderSceneLoadResult result, {
    required String message,
  }) onApplyEngineSceneResult;
  final Future<void> Function() onClearSelection;
  final VoidCallback onCopySelectedElements;
  final void Function(String kind) onSelectElementsByKind;
  final VoidCallback onShowSelectByCategoryDialog;
  final ValueChanged<RenderSceneObject> onStartEditingSurfaceBoundary;
  final ValueChanged<RenderSceneObject> onStartWallOpeningAuthoring;
  final ValueChanged<RenderSceneOrbitProjectionStyle> onSetOrbitProjectionStyle;
  final VoidCallback onFitCamera;
  final VoidCallback onShowSectionBoxDialog;
  final VoidCallback onApplyHumanEyeHeight;
  final ValueChanged<RenderSceneDisplayStyle> onSetDisplayStyle;
  final VoidCallback onSyncOpeningDraft;
  final ValueChanged<RenderSceneSurfaceDrawMode> onSetSurfaceDrawMode;
  final VoidCallback onUndoSurfaceDraft;
  final VoidCallback onToggleBoundaryClosed;
  final Future<void> Function() onRepairWallJoins;
  final Future<void> Function(RenderSceneInteractionMode mode) onSetInteractionMode;
  final Future<void> Function(WallDrawMode mode) onSetWallDrawMode;
  final Future<void> Function() onConfirmDraft;
  final Future<void> Function() onCancelDraft;
  final void Function(VoidCallback fn) notifyState;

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
      visibleKinds: getVisibleKinds(),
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
      showDeferredInteriorAction: hasDeferredProjectDetails(),
      onLoadInterior: onLoadInterior,
    );
  }

  Widget _buildInspectorPanel({
    required BuildContext context,
    required RenderScene? scene,
    required InspectorTarget inspectorTarget,
  }) {
    final mode = draftSession.interactionMode;
    final units = getUnits();
    final projectionMode = getProjectionMode();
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
                    viewRangeMeters: getPlanViewRangeMeters(),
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
                    orbitProjectionStyle: getOrbitProjectionStyle(),
                    onOrbitProjectionStyleChanged: onSetOrbitProjectionStyle,
                    onFitCamera: onFitCamera,
                    hasSectionBox: viewportController.hasSectionBox,
                    onSectionBox: onShowSectionBoxDialog,
                    onOpenRender: onOpenRenderDialog,
                    onHumanEyeHeight: onApplyHumanEyeHeight,
                    displayStyle: getDisplayStyle(),
                    onDisplayStyleChanged: onSetDisplayStyle,
                  ),
              ],
            ],
    );
  }
}
