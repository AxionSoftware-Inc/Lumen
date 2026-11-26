import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/application/concurrency/async_serial_queue.dart';
import '../../../core/application/engine/viewer_engine_contracts.dart';
import '../../../core/application/engine/viewer_project_session.dart';
import '../../../core/application/render_scene/render_scene_models.dart';
import '../../../core/domain/units/project_unit_settings.dart';
import '../../annotations/application/annotation_workspace_runtime.dart';
import '../../elements/application/bim_element_registry.dart';
import '../../elements/application/opening_element_parameters.dart';
import '../../viewer/application/workspace/view_workspace_store.dart';
import '../../viewer/domain/view/view_configuration.dart';
import '../../viewer/presentation/selection_controller.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_planar.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../viewer/presentation/workspace/workspace_chrome.dart';
import '../application/authoring_command_service.dart';
import '../application/geometry/surface_authoring_geometry.dart';
import '../application/roof/automatic_flat_roof_planner.dart';
import '../application/scene/render_scene_editor.dart';
import '../application/scene/render_scene_ground_helper.dart';
import 'tools/level_tool_controller.dart';
import 'tools/opening_tool_controller.dart';
import 'tools/stair_tool_controller.dart';
import 'tools/surface_tool_controller.dart';
import 'tools/trim_extend_tool_controller.dart';
import 'tools/wall_tool_controller.dart';
import 'viewer_draft_session_controller.dart';

/// Coordinates selection, visibility, tool-mode switching, draft clearing,
/// and authoritative scene mutation application.
class AuthoringStateCoordinator {
  const AuthoringStateCoordinator({
    required this.uiController,
    required this.draftSession,
    required this.wallTool,
    required this.levelTool,
    required this.openingTool,
    required this.surfaceTool,
    required this.stairTool,
    required this.trimTool,
    required this.viewportController,
    required this.selectionController,
    required this.authoringCommands,
    required this.viewWorkspace,
    required this.sceneCommitQueue,
    required this.isMounted,
    required this.getUnits,
    required this.isEngineBacked,
    required this.getEngineRepository,
    required this.getScene,
    required this.setScene,
    required this.getVisibleKinds,
    required this.setVisibleKindsState,
    required this.getActiveLevelId,
    required this.setActiveLevelIdState,
    required this.getActiveSectionView,
    required this.setActiveSectionViewState,
    required this.getProjectionMode,
    required this.setProjectionModeState,
    required this.getSceneDataRevision,
    required this.incrementSceneDataRevision,
    required this.getProjectHasChanges,
    required this.setProjectHasChangesState,
    required this.getCustomGroundPlane,
    required this.setCustomGroundPlaneState,
    required this.getCustomGroundElevation,
    required this.setCustomGroundElevationState,
    required this.getCustomGroundColor,
    required this.setCustomGroundColorState,
    required this.getGroundPlaneDeleted,
    required this.setGroundPlaneDeletedState,
    required this.activeLevel,
    required this.nextHigherLevel,
    required this.setActiveLevel,
    required this.setProjectionMode,
    required this.syncSurfaceDraftPreview,
    required this.syncSurfaceDraftFromWalls,
    required this.syncWallArcDraft,
    required this.resolveInitialLevelId,
    required this.usesProjectionDefaultVisibility,
    required this.setUsesProjectionDefaultVisibility,
    required this.defaultVisibleKindsForProjection,
    required this.sanitizeVisibleKinds,
    required this.ensurePlanCoreVisibility,
    required this.sceneForViewport,
    required this.scheduleRecoveryAutosave,
    required this.mergeCustomizationsIntoScene,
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
  final RenderSceneViewportController viewportController;
  final SelectionController selectionController;
  final AuthoringCommandService authoringCommands;
  final ViewWorkspaceStore viewWorkspace;
  final AsyncSerialQueue sceneCommitQueue;
  final bool Function() isMounted;
  final ProjectUnitSettings Function() getUnits;
  final bool Function() isEngineBacked;
  final ViewerEngineSession? Function() getEngineRepository;
  final RenderScene? Function() getScene;
  final void Function(RenderScene? scene) setScene;
  final Set<String> Function() getVisibleKinds;
  final void Function(Set<String> kinds) setVisibleKindsState;
  final int? Function() getActiveLevelId;
  final void Function(int? id) setActiveLevelIdState;
  final RenderSceneSection? Function() getActiveSectionView;
  final void Function(RenderSceneSection? section) setActiveSectionViewState;
  final RenderSceneProjectionMode Function() getProjectionMode;
  final void Function(RenderSceneProjectionMode mode) setProjectionModeState;
  final int Function() getSceneDataRevision;
  final void Function() incrementSceneDataRevision;
  final bool Function() getProjectHasChanges;
  final void Function(bool value) setProjectHasChangesState;
  final RenderSceneObject? Function() getCustomGroundPlane;
  final void Function(RenderSceneObject? plane) setCustomGroundPlaneState;
  final double? Function() getCustomGroundElevation;
  final void Function(double? elevation) setCustomGroundElevationState;
  final String? Function() getCustomGroundColor;
  final void Function(String? color) setCustomGroundColorState;
  final bool Function() getGroundPlaneDeleted;
  final void Function(bool deleted) setGroundPlaneDeletedState;
  final RenderSceneLevel? Function(RenderScene scene) activeLevel;
  final RenderSceneLevel? Function(RenderScene scene, int baseLevelId) nextHigherLevel;
  final Future<void> Function(int levelId) setActiveLevel;
  final Future<void> Function(RenderSceneProjectionMode mode) setProjectionMode;
  final void Function() syncSurfaceDraftPreview;
  final void Function(RenderScene scene) syncSurfaceDraftFromWalls;
  final void Function() syncWallArcDraft;
  final int? Function(RenderScene scene, {int? preferred}) resolveInitialLevelId;
  final bool Function() usesProjectionDefaultVisibility;
  final void Function(bool value) setUsesProjectionDefaultVisibility;
  final Set<String> Function(RenderScene scene) defaultVisibleKindsForProjection;
  final Set<String> Function({required RenderScene scene, required Set<String> visibleKinds}) sanitizeVisibleKinds;
  final Set<String> Function(Set<String> kinds, RenderScene scene) ensurePlanCoreVisibility;
  final RenderScene Function(RenderScene scene) sceneForViewport;
  final void Function() scheduleRecoveryAutosave;
  final RenderScene Function(RenderScene baseScene) mergeCustomizationsIntoScene;
  final void Function(VoidCallback fn) notifyState;

  Future<void> setVisibleKinds(Set<String> kinds) async {
    notifyState(() {
      setVisibleKindsState(kinds);
      setUsesProjectionDefaultVisibility(false);
      uiController.statusMessage =
          kinds.isEmpty ? 'Showing all categories' : 'Updated category filter';
    });

    await viewportController.setVisibleKinds(kinds);
  }

  Future<void> selectObject(RenderSceneObject object) async {
    final id = object.elementId?.toString();

    notifyState(() {
      uiController.showSidePanel = true;
      uiController.sidePanelTab = WorkspaceSidePanelTab.inspector;
      uiController.statusMessage = id == null
          ? 'Selected ${prettySceneKind(object.kind)}'
          : 'Selected ${prettySceneKind(object.kind)} #$id';
    });

    // The interaction module may already have created a multi-selection. Keep
    // it intact while making the clicked item the active Inspector object.
    if (id == null || !viewportController.selectedElementIds.contains(id)) {
      await selectionController.selectObject(object);
    } else {
      await viewportController.highlightElement(id);
    }
  }

  Future<void> clearSelection() async {
    notifyState(() {
      uiController.showSidePanel = true;
      uiController.sidePanelTab = WorkspaceSidePanelTab.projectBrowser;
      uiController.statusMessage = 'Selection cleared';
    });

    await selectionController.clear();
  }

  Future<void> selectLevel(RenderSceneLevel level) async {
    await setActiveLevel(level.levelId);
    if (!isMounted()) {
      return;
    }
    notifyState(() {
      uiController.showSidePanel = true;
      uiController.sidePanelTab = WorkspaceSidePanelTab.inspector;
      uiController.statusMessage = 'Selected ${level.name}';
      uiController.editStatusMessage =
          '${level.name}: ${getUnits().formatLength(level.elevationMeters)}. Edit it in Inspector or drag the level line.';
    });
    await selectionController.selectLevel(level.levelId);
  }

  Future<void> setInteractionMode(RenderSceneInteractionMode mode) async {
    if (draftSession.interactionMode == mode) {
      return;
    }

    // A projection switch reloads the engine scene and intentionally resets
    // transient authoring state. Do that first, then activate the requested
    // tool so Floor/Ceiling/Roof stays active when it brings the user to plan.
    if (mode.requiresPlanProjection &&
        getProjectionMode() != kDefaultPlanProjectionMode) {
      await setProjectionMode(kDefaultPlanProjectionMode);
    }

    if (mode.prefersElevationProjection &&
        !getProjectionMode().isElevation) {
      await setProjectionMode(kDefaultElevationProjectionMode);
    }

    final selected = selectedObject(getScene());

    notifyState(() {
      draftSession.interactionMode = mode;
      if (mode != RenderSceneInteractionMode.select) {
        uiController.showSidePanel = true;
        uiController.sidePanelTab = WorkspaceSidePanelTab.inspector;
      }
      uiController.editStatusMessage = mode == RenderSceneInteractionMode.select
          ? 'Selection mode'
          : mode == RenderSceneInteractionMode.addSection
              ? 'Qirqim (Section) chizish: rejadagi boshlang‘ich nuqtani bosing'
              : 'Editing mode: ${mode.authoringLabel}';
      uiController.statusMessage = uiController.editStatusMessage;
    });

    await viewportController.setInteractionMode(mode);
    await clearDraft();

    if (mode == RenderSceneInteractionMode.addDoor ||
        mode == RenderSceneInteractionMode.addWindow) {
      openingTool.prepareForCreation(
        window: mode == RenderSceneInteractionMode.addWindow,
      );
    }

    if (mode == RenderSceneInteractionMode.addFloor ||
        mode == RenderSceneInteractionMode.addCeiling ||
        mode == RenderSceneInteractionMode.addRoof) {
      surfaceTool.drawMode = RenderSceneSurfaceDrawMode.pickWalls;
      if (mode == RenderSceneInteractionMode.addFloor) {
        surfaceTool.floorAssemblyId = getScene()?.floorTypes.firstOrNull?.id ?? 0;
      }
      if (mode == RenderSceneInteractionMode.addRoof) {
        surfaceTool.roofAssemblyId = getScene()?.roofTypes.firstOrNull?.id ?? 0;
        final scene = getScene();
        if (scene != null && scene.levels.isNotEmpty) {
          final activeElevation =
              scene.levelById(getActiveLevelId())?.elevationMeters ?? 0.0;
          final higherLevel = scene.levels.cast<RenderSceneLevel?>().firstWhere(
                (l) => l != null && l.elevationMeters > activeElevation,
                orElse: () =>
                    scene.levelById(getActiveLevelId()) ?? scene.levels.last,
              );
          surfaceTool.roofLevelId = higherLevel?.levelId ?? getActiveLevelId();
        } else {
          surfaceTool.roofLevelId = getActiveLevelId();
        }
      }
      if (isMounted()) {
        notifyState(() {
          uiController.editStatusMessage =
              'Pick Walls: tap each enclosing wall. Selected walls turn blue; use Undo to remove the last one.';
        });
      }
    }

    if (mode == RenderSceneInteractionMode.addStair) {
      final scene = getScene();
      final base = scene == null ? null : activeLevel(scene);
      final top = base == null || scene == null
          ? null
          : nextHigherLevel(scene, base.levelId);
      stairTool
        ..setBaseLevelId(base?.levelId)
        ..setTopLevelId(top?.levelId);
    }

    if (mode == RenderSceneInteractionMode.addRoom &&
        isEngineBacked() &&
        getEngineRepository() != null) {
      try {
        final result = await authoringCommands.detectRooms();
        await applyEngineSceneResult(
          result,
          message: 'Room tool ready: closed room boundaries detected.',
        );
      } catch (error) {
        if (isMounted()) {
          notifyState(() {
            uiController.editStatusMessage = 'Room detection failed: $error';
            uiController.statusMessage = uiController.editStatusMessage;
          });
        }
      }
    }

    if (mode == RenderSceneInteractionMode.moveOpening &&
        selected != null &&
        (selected.kindKey == 'door' || selected.kindKey == 'window')) {
      notifyState(() {
        primeOpeningDraftFromObject(selected);
      });
    }

    if (mode == RenderSceneInteractionMode.addRoof) {
      await prepareAutomaticFlatRoof();
    }
  }

  Future<void> setWallDrawMode(WallDrawMode mode) async {
    if (draftSession.interactionMode != RenderSceneInteractionMode.addWall ||
        wallTool.drawMode == mode) {
      return;
    }

    final hadChainEndpoint = wallTool.chainEndpoint != null;
    wallTool.switchDrawMode(mode);
    viewportController.clearDraft();
    if (mode == WallDrawMode.arc) {
      syncWallArcDraft();
    } else if (wallTool.start != null) {
      viewportController.setWallDraft(
        wallTool.start,
        wallTool.end ?? wallTool.start,
      );
    }
    if (!isMounted()) return;
    notifyState(() {
      uiController.editStatusMessage = hadChainEndpoint
          ? mode == WallDrawMode.arc
              ? 'Arc mode: set two endpoints, then drag the midpoint handle for radius.'
              : mode == WallDrawMode.straight
                  ? 'Continue from the last wall endpoint.'
                  : mode.description
          : mode.description;
      uiController.statusMessage = uiController.editStatusMessage;
    });
  }

  Future<void> prepareAutomaticFlatRoof() async {
    final scene = getScene();
    final baseLevelId = getActiveLevelId();
    if (scene == null || baseLevelId == null) {
      return;
    }

    final plan = AutomaticFlatRoofPlanner.plan(
      scene: scene,
      baseLevelId: baseLevelId,
    );
    if (plan == null) {
      notifyState(() {
        uiController.editStatusMessage =
            'Automatic roof requires a wall top level or a higher level.';
      });
      return;
    }

    final polygon = RenderSceneEditor.surfacePolygonForWalls(plan.boundWalls);
    if (polygon == null || polygon.length < 3) {
      notifyState(() {
        uiController.editStatusMessage =
            'Automatic roof needs one closed outer wall loop. Select a wall loop or draw a footprint for a complex plan.';
      });
      return;
    }
    if (plan.existingRoof) {
      notifyState(() {
        uiController.editStatusMessage =
            'This level already has a roof. No duplicate was created; edit the existing roof instead.';
      });
      return;
    }
    surfaceTool
      ..drawMode = RenderSceneSurfaceDrawMode.pickWalls
      ..replaceWallIds(
        plan.boundWalls.map((wall) => wall.elementId!).toList(growable: false),
      )
      ..replacePoints(polygon);
    notifyState(() {
      setActiveLevelIdState(plan.roofLevelId);
      uiController.editStatusMessage =
          'Automatic roof footprint ready: ${plan.boundWalls.length} walls on ${scene.levelById(plan.roofLevelId)?.name ?? 'Level'}. Tap Confirm.';
    });
    viewportController.setSurfaceDraft(
      RenderSceneSurfaceDraft(kind: 'roof', points: polygon, closed: true),
    );
  }

  void setSurfaceDrawMode(RenderSceneSurfaceDrawMode value) {
    if (surfaceTool.drawMode == value) {
      return;
    }
    notifyState(() {
      surfaceTool.drawMode = value;
      surfaceTool.start = null;
      surfaceTool.end = null;
      surfaceTool.points.clear();
      surfaceTool.wallIds.clear();
      surfaceTool.reopenBoundary();
      uiController.editStatusMessage = switch (value) {
        RenderSceneSurfaceDrawMode.polyline =>
          'Boundary sketch: drag one straight segment at a time around the room. Close it, then Finish.',
        RenderSceneSurfaceDrawMode.rectangle =>
          'Rectangle sketch: tap two opposite corners.',
        RenderSceneSurfaceDrawMode.pickWalls =>
          'Pick Walls: tap enclosing walls, then Finish.',
        RenderSceneSurfaceDrawMode.autoRoom =>
          'Auto Room: tap a room to create the system.',
      };
    });
    viewportController.setSurfaceDraft(null);
  }

  void undoSurfaceDraft() {
    final scene = getScene();
    if (!surfaceTool.undoLast()) return;
    if (surfaceTool.drawMode == RenderSceneSurfaceDrawMode.pickWalls &&
        scene != null) {
      syncSurfaceDraftFromWalls(scene);
    } else {
      syncSurfaceDraftPreview();
    }
    notifyState(() {
      uiController.editStatusMessage = switch (surfaceTool.drawMode) {
        RenderSceneSurfaceDrawMode.polyline => surfaceTool.boundaryClosed
            ? 'Boundary reopened. Undo again to remove the last point.'
            : (surfaceTool.points.isEmpty
                ? 'Chegara chizmasi bekor qilindi. Boshlash uchun ekranga teging.'
                : '${surfaceTool.points.length} boundary points remain. Add the next corner or close the contour.'),
        RenderSceneSurfaceDrawMode.pickWalls =>
          '${surfaceTool.wallIds.length} picked walls remain.',
        RenderSceneSurfaceDrawMode.rectangle =>
          'Rectangle cleared. Drag again to draw.',
        RenderSceneSurfaceDrawMode.autoRoom => 'Tap a room.',
      };
    });
  }

  void toggleBoundaryClosed() {
    if (surfaceTool.drawMode != RenderSceneSurfaceDrawMode.polyline) {
      return;
    }
    if (surfaceTool.boundaryClosed) {
      surfaceTool.reopenBoundary();
      surfaceTool.end = surfaceTool.points.lastOrNull;
      syncSurfaceDraftPreview();
      notifyState(() {
        uiController.editStatusMessage =
            'Boundary reopened. Fix the pink sketch, then close it again.';
      });
      return;
    }

    final points = surfaceTool.points;
    if (!SurfaceAuthoringGeometry.isValidBoundary(points, closed: true)) {
      notifyState(() {
        uiController.editStatusMessage = SurfaceAuthoringGeometry.boundaryValidationMessage(
          points,
          closed: false,
        );
      });
      return;
    }
    surfaceTool.closeBoundary();
    surfaceTool.end = points.firstOrNull;
    syncSurfaceDraftPreview();
    notifyState(() {
      uiController.editStatusMessage =
          'Boundary closed. Check the pink outline, then tap Finish.';
    });
  }

  Future<void> clearDraft() async {
    final scene = getScene();
    final level = scene == null ? null : activeLevel(scene);
    wallTool.reset();
    levelTool.reset();
    openingTool.reset();
    surfaceTool.reset(
      levelElevation: level?.elevationMeters ?? 0.0,
      defaultHeight: level?.defaultWallHeightMeters ??
          RenderSceneEditor.defaultWallHeightMeters,
    );
    stairTool.reset();
    trimTool.reset();
    notifyState(() {
      draftSession.draftWallStart = null;
      draftSession.draftWallEnd = null;
      draftSession.draftSectionStart = null;
      draftSession.draftSectionEnd = null;
      draftSession.draftMoveTarget = null;
      draftSession.draftRoom = null;
      draftSession.draftRoomPoint = null;
      draftSession.draftRoomValid = false;
      draftSession.moveAnchorPoint = null;
      draftSession.moveWallOriginalStart = null;
      draftSession.moveWallOriginalEnd = null;
      draftSession.draftWallArcGeometry = null;
      draftSession.draftMoveElementPoint = null;
      draftSession.draftMoveLevelId = null;
      draftSession.moveLevelOriginalElevation = null;
      draftSession.wallMoveMode = WallMoveMode.translate;
      draftSession.openingGestureActive = false;
      draftSession.editingSurfaceTarget = null;
      draftSession.draggingSurfaceVertexIndex = null;
    });

    viewportController.clearDraft();
  }

  Future<void> rotateSelectedObject({double angleDegrees = 90.0}) async {
    final scene = getScene();
    if (scene == null) return;
    final selectedIds = viewportController.selectedElementIds
        .map(int.tryParse)
        .whereType<int>()
        .toSet();
    if (selectedIds.isEmpty) {
      final selected = selectedObject(scene);
      if (selected?.elementId != null) selectedIds.add(selected!.elementId!);
    }
    if (selectedIds.isEmpty) {
      notifyState(() {
        uiController.editStatusMessage = 'Aylantirish uchun elementni tanlang.';
      });
      return;
    }
    final angleRadians = angleDegrees * math.pi / 180.0;
    if (isEngineBacked() && getEngineRepository() != null) {
      for (final id in selectedIds) {
        final obj = scene.objects.where((o) => o.elementId == id).firstOrNull;
        final center = obj?.bounds.center ?? RenderScenePoint.zero();
        final result = await authoringCommands.rotateElement(
          elementId: id,
          angleRadians: angleRadians,
          centerX: center.x,
          centerY: center.y,
        );
        await applyEngineSceneResult(
          result,
          message: '${obj != null ? prettySceneKind(obj.kind) : 'Element'} 90° aylantirildi.',
        );
      }
    }
  }

  Future<void> deleteSelectedObject() async {
    final scene = getScene();
    if (scene == null) {
      notifyState(() {
        uiController.editStatusMessage = 'Select an object before deleting.';
      });
      return;
    }

    final selectedIds = viewportController.selectedElementIds
        .map(int.tryParse)
        .whereType<int>()
        .toSet();
    final activeId = int.tryParse(viewportController.selectedElementId ?? '');
    if (activeId != null) {
      selectedIds.add(activeId);
    }
    if (selectedIds.isEmpty) {
      final selected = selectedObject(scene);
      if (selected?.elementId != null) selectedIds.add(selected!.elementId!);
    }
    if (selectedIds.isEmpty) {
      notifyState(() {
        uiController.editStatusMessage = 'Select an object before deleting.';
      });
      return;
    }

    final containsGround = selectedIds.contains(RenderSceneGroundHelper.defaultGroundElementId) ||
        scene.objects.any((o) => selectedIds.contains(o.elementId) && (o.kindKey == 'site' || o.metadata['is_ground_plane'] == true));
    if (containsGround) {
      setGroundPlaneDeletedState(true);
      setCustomGroundPlaneState(null);
      setCustomGroundElevationState(null);
      setCustomGroundColorState(null);
    }

    final repository = getEngineRepository();
    if (isEngineBacked() && repository != null) {
      final selectedObjects = scene.objects
          .where((object) => selectedIds.contains(object.elementId))
          .toList(growable: false)
        ..sort((a, b) {
          final aOpening = a.kindKey == 'door' || a.kindKey == 'window';
          final bOpening = b.kindKey == 'door' || b.kindKey == 'window';
          return aOpening == bOpening ? 0 : (aOpening ? -1 : 1);
        });
      final idsToDelete = selectedObjects.isNotEmpty
          ? selectedObjects
              .where((o) =>
                  o.elementId != null &&
                  o.elementId != RenderSceneGroundHelper.defaultGroundElementId &&
                  o.kindKey != 'site' &&
                  o.metadata['is_ground_plane'] != true)
              .map((o) => o.elementId!)
              .toList(growable: false)
          : selectedIds
              .where((id) => id != RenderSceneGroundHelper.defaultGroundElementId)
              .toList(growable: false);
      RenderSceneLoadResult? result;
      for (final elementId in idsToDelete) {
        try {
          result = await repository.deleteElement(elementId: elementId);
        } catch (_) {
          // Native delete may fail for elements not registered in native document
        }
      }
      if (result?.scene != null) {
        await viewportController.selectElements(const <String>{});
        await viewportController.highlightElement(null);
        await applyEngineSceneResult(
          result!,
          message: '${selectedIds.length} object(s) deleted.',
        );
        return;
      }
    }

    var nextScene = scene;
    for (final id in selectedIds) {
      final target = nextScene.objectByStableId(id.toString()) ??
          nextScene.objectById(id);
      if (target != null) {
        nextScene = RenderSceneEditor.deleteObject(
          scene: nextScene,
          target: target,
        );
      }
    }
    await viewportController.selectElements(const <String>{});
    await viewportController.highlightElement(null);
    await applySceneChange(
      nextScene,
      message: '${selectedIds.length} object(s) deleted.',
      authoritative: true,
    );
  }

  Future<void> applySceneChange(
    RenderScene nextScene, {
    required String message,
    bool authoritative = false,
    int? revealElementId,
    int? selectElementId,
  }) {
    // Reserve the next presentation revision before entering the queue. This
    // invalidates any deferred read immediately, even while the native
    // command's scene snapshot is waiting for its turn to render.
    incrementSceneDataRevision();
    final sceneDataRevision = getSceneDataRevision();
    return sceneCommitQueue.run(
      () => applySceneChangeNow(
        nextScene,
        message: message,
        authoritative: authoritative,
        revealElementId: revealElementId,
        selectElementId: selectElementId,
        sceneDataRevision: sceneDataRevision,
      ),
    );
  }

  Future<void> applySceneChangeNow(
    RenderScene nextScene, {
    required String message,
    bool authoritative = false,
    int? revealElementId,
    int? selectElementId,
    required int sceneDataRevision,
  }) async {
    // Engine mutations are already serialized, so a newer queued snapshot
    // contains every change represented by this one. Do not spend a native
    // scene rebuild on an intermediate snapshot after several rapid edits;
    // this is the presentation-side latest-wins rule that keeps the viewport
    // responsive without dropping any document mutation.
    if (sceneDataRevision != getSceneDataRevision()) return;
    if (!authoritative) {
      notifyState(() {
        uiController.editStatusMessage =
            'The engine is not connected: preview is available, but the model is read-only.';
      });
      return;
    }
    final previousSelectedId = viewportController.selectedElementId;
    final previousSelectedLevelId = viewportController.selectedLevelId;
    final previousHighlightedId = viewportController.highlightedElementId;
    final selectedBefore = selectedObject(nextScene);
    final nextSelected = previousSelectedId != null
        ? nextScene.objectByStableId(previousSelectedId)
        : null;
    final resolvedLevelId = resolveInitialLevelId(
      nextScene,
      preferred: getActiveLevelId(),
    );
    viewWorkspace.clearSheetCache();
    viewportController.invalidateRetainedNativeScene();
    AnnotationWorkspaceRuntime.syncWithScene(nextScene);

    final nextViewportScene = sceneForViewport(nextScene);
    final nextVisibleKinds = usesProjectionDefaultVisibility()
        ? defaultVisibleKindsForProjection(nextScene)
        : sanitizeVisibleKinds(
            visibleKinds: getVisibleKinds(),
            scene: nextScene,
          );
    final resolvedVisibleKinds = ensurePlanCoreVisibility(
      nextVisibleKinds,
      nextScene,
    );
    // A newly created element must remain visible even when the user has an
    // explicit category filter active.  Placement is a focused authoring
    // action: reveal only the new element's category, preserving every other
    // filter choice instead of resetting the whole visibility policy.
    final revealedKind = revealElementId == null
        ? null
        : nextScene.objectById(revealElementId)?.kindKey;
    if (revealedKind != null) {
      resolvedVisibleKinds.add(revealedKind);
    }

    // Publish the semantic scene and its presentation policy together. An
    // intermediate frame with a new scene but stale visibility/active-level
    // state could resize overlays while the native viewport was committing,
    // which made a wall endpoint appear to jump on release.
    notifyState(() {
      setScene(nextScene);
      setProjectHasChangesState(true);
      setActiveLevelIdState(resolvedLevelId);
      setActiveSectionViewState(null);
      uiController.statusMessage = message;
      uiController.editStatusMessage = message;
      uiController.loadError = null;
      setVisibleKindsState(resolvedVisibleKinds);
    });

    // A delete can remove the active renderable. Clear its native selection
    // before rebuilding Filament so a frame never tries to tint/highlight an
    // entity that has just been destroyed, which showed up as a tablet flash.
    final wasElementDeleted = (previousSelectedId != null && nextSelected == null) ||
        viewportController.selectedElementIds.isEmpty;
    if (wasElementDeleted) {
      await viewportController.selectElements(const <String>{});
      await viewportController.highlightElement(null);
    } else if (previousSelectedId != null && nextSelected == null) {
      await viewportController.selectElement(null);
      await viewportController.highlightElement(null);
    }

    final hasNativeGeometry = viewportController.hasNativeGeometry ||
        viewportController.hasRetainedNativeScene;
    // Real element deletions must invalidate native cache and rebuild via
    // loadRenderSceneJson so Filament removes the deleted object from the GPU.
    // Ground plane deletion is the only deletion that preserves the native geometry cache.
    final isGroundOnlyDelete = wasElementDeleted &&
        getGroundPlaneDeleted() &&
        nextScene.objects
                .where((o) =>
                    o.kindKey != 'site' &&
                    o.metadata['is_ground_plane'] != true)
                .length ==
            getScene()?.objects
                .where((o) =>
                    o.kindKey != 'site' &&
                    o.metadata['is_ground_plane'] != true)
                .length;
    final preserveNative = (!wasElementDeleted || isGroundOnlyDelete) &&
        getProjectionMode() == RenderSceneProjectionMode.topDown &&
        hasNativeGeometry;
    // Scene and its visibility policy are one viewport presentation commit.
    await viewportController.updateRenderScene(
      nextViewportScene,
      preserveNativeGeometry: preserveNative,
      syncCompatibilitySceneWithNativeGeometry: preserveNative &&
          getProjectionMode() == RenderSceneProjectionMode.topDown,
      visibleKinds: getVisibleKinds(),
    );

    if (selectElementId != null &&
        nextScene.objectById(selectElementId) != null) {
      // Selection and visibility are committed together for placement. This
      // avoids restoring the previous wall/level selection for one frame and
      // makes the newly placed family the only active Inspector object.
      final selectedId = selectElementId.toString();
      await viewportController.selectElements(
        <String>{selectedId},
        activeElementId: selectedId,
      );
      await viewportController.highlightElement(selectedId);
      scheduleRecoveryAutosave();
      return;
    }

    if (previousSelectedLevelId != null &&
        nextScene.levelById(previousSelectedLevelId) != null) {
      await viewportController.selectLevel(previousSelectedLevelId);
      scheduleRecoveryAutosave();
      return;
    }

    if (nextSelected != null) {
      await viewportController.selectElement(
        nextSelected.elementId?.toString(),
      );
      await viewportController.highlightElement(
        nextSelected.elementId?.toString(),
      );
    } else if (previousSelectedId != null) {
      await viewportController.selectElement(null);
      await viewportController.highlightElement(null);
    } else if (selectedBefore != null) {
      await viewportController.selectElement(
        selectedBefore.elementId?.toString(),
      );
      await viewportController.highlightElement(
        selectedBefore.elementId?.toString(),
      );
    } else {
      await viewportController.highlightElement(previousHighlightedId);
    }
    scheduleRecoveryAutosave();
  }

  Future<void> applyEngineSceneResult(
    RenderSceneLoadResult result, {
    required String message,
    int? revealElementId,
    int? selectElementId,
  }) async {
    if (result.scene == null) {
      notifyState(() {
        uiController.editStatusMessage = result.errors.isNotEmpty
            ? result.errors.join('\n')
            : 'Engine update failed.';
      });
      return;
    }
    var nextScene = result.scene!;
    final groundInResult = RenderSceneGroundHelper.findGround(nextScene);
    if (!getGroundPlaneDeleted() && groundInResult != null) {
      setCustomGroundPlaneState(groundInResult);
      setCustomGroundElevationState((groundInResult.metadata['elevation'] as num?)?.toDouble());
      setCustomGroundColorState(groundInResult.metadata['material_color']?.toString());
    }
    nextScene = mergeCustomizationsIntoScene(nextScene);
    await applySceneChange(
      nextScene,
      message: message,
      authoritative: true,
      revealElementId: revealElementId,
      selectElementId: selectElementId,
    );
  }

  RenderSceneObject? selectedObject(RenderScene? scene) {
    if (scene == null) {
      return null;
    }

    final selectedId = viewportController.selectedElementId;
    if (selectedId == null) {
      return null;
    }

    final parsedId = int.tryParse(selectedId);
    return scene.objectById(parsedId);
  }

  void primeOpeningDraftFromObject(RenderSceneObject object) {
    openingTool.loadFromMetadata(object.metadata);
  }

  List<String> availableKinds(RenderScene? scene) {
    if (scene == null) {
      return <String>[];
    }

    final available = scene.kindCounts.keys.toSet();
    final ordered = <String>[
      for (final kind in BimElementRegistry.standard.coreKindOrder)
        if (available.contains(kind)) kind,
      for (final kind in available)
        if (!BimElementRegistry.standard.coreKindOrder.contains(kind)) kind,
    ];

    return ordered;
  }

}
