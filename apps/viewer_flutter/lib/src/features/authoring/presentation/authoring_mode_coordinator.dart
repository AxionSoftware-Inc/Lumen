import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/application/engine/viewer_project_session.dart';
import '../../../core/application/render_scene/render_scene_models.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_planar.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../viewer/presentation/workspace/workspace_chrome.dart';
import '../../viewer/presentation/workspace/workspace_session_state.dart';
import '../application/authoring_command_service.dart';
import 'tools/opening_tool_controller.dart';
import 'tools/stair_tool_controller.dart';
import 'tools/surface_tool_controller.dart';
import 'tools/wall_tool_controller.dart';
import 'viewer_draft_session_controller.dart';

/// Handles interaction-mode and wall-draw-mode switching for
/// [AuthoringStateCoordinator].
class AuthoringModeCoordinator {
  const AuthoringModeCoordinator({
    required this.uiController,
    required this.sessionState,
    required this.draftSession,
    required this.wallTool,
    required this.openingTool,
    required this.surfaceTool,
    required this.stairTool,
    required this.viewportController,
    required this.authoringCommands,
    required this.isMounted,
    required this.isEngineBacked,
    required this.getEngineRepository,
    required this.activeLevel,
    required this.nextHigherLevel,
    required this.setProjectionMode,
    required this.syncWallArcDraft,
    required this.selectedObject,
    required this.clearDraft,
    required this.prepareAutomaticFlatRoof,
    required this.primeOpeningDraftFromObject,
    required this.applyEngineSceneResult,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final WorkspaceSessionState sessionState;
  final ViewerDraftSessionController draftSession;
  final WallToolController wallTool;
  final OpeningToolController openingTool;
  final SurfaceToolController surfaceTool;
  final StairToolController stairTool;
  final RenderSceneViewportController viewportController;
  final AuthoringCommandService authoringCommands;
  final bool Function() isMounted;
  final bool Function() isEngineBacked;
  final ViewerEngineSession? Function() getEngineRepository;
  final RenderSceneLevel? Function(RenderScene scene) activeLevel;
  final RenderSceneLevel? Function(RenderScene scene, int baseLevelId)
      nextHigherLevel;
  final Future<void> Function(RenderSceneProjectionMode mode) setProjectionMode;
  final void Function() syncWallArcDraft;
  final RenderSceneObject? Function(RenderScene? scene) selectedObject;
  final Future<void> Function() clearDraft;
  final Future<void> Function() prepareAutomaticFlatRoof;
  final void Function(RenderSceneObject object) primeOpeningDraftFromObject;
  final Future<void> Function(
    RenderSceneLoadResult result, {
    required String message,
    int? revealElementId,
    int? selectElementId,
  }) applyEngineSceneResult;
  final void Function(VoidCallback fn) notifyState;

  Future<void> setInteractionMode(RenderSceneInteractionMode mode) async {
    if (draftSession.interactionMode == mode) {
      return;
    }

    if (mode.requiresPlanProjection &&
        sessionState.projectionMode != kDefaultPlanProjectionMode) {
      await setProjectionMode(kDefaultPlanProjectionMode);
    }

    if (mode.prefersElevationProjection &&
        !sessionState.projectionMode.isElevation) {
      await setProjectionMode(kDefaultElevationProjectionMode);
    }

    final selected = selectedObject(sessionState.scene);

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
              : mode == RenderSceneInteractionMode.addCamera
                  ? 'Kamera qo‘yish (Revit): rejadagi kamera turadigan nuqtani bosing yoki torting'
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
        mode == RenderSceneInteractionMode.addSlab ||
        mode == RenderSceneInteractionMode.addCeiling ||
        mode == RenderSceneInteractionMode.addRoof) {
      surfaceTool.drawMode = RenderSceneSurfaceDrawMode.pickWalls;
      if (mode == RenderSceneInteractionMode.addFloor ||
          mode == RenderSceneInteractionMode.addSlab) {
        surfaceTool.floorAssemblyId =
            sessionState.scene?.floorTypes.firstOrNull?.id ?? 0;
        if (mode == RenderSceneInteractionMode.addSlab) {
          surfaceTool.thicknessMeters = 0.25;
        }
      }
      if (mode == RenderSceneInteractionMode.addRoof) {
        surfaceTool.roofAssemblyId =
            sessionState.scene?.roofTypes.firstOrNull?.id ?? 0;
        final scene = sessionState.scene;
        if (scene != null && scene.levels.isNotEmpty) {
          final activeElevation =
              scene.levelById(sessionState.activeLevelId)?.elevationMeters ??
                  0.0;
          final higherLevel = scene.levels.cast<RenderSceneLevel?>().firstWhere(
                (l) => l != null && l.elevationMeters > activeElevation,
                orElse: () =>
                    scene.levelById(sessionState.activeLevelId) ??
                    scene.levels.last,
              );
          surfaceTool.roofLevelId =
              higherLevel?.levelId ?? sessionState.activeLevelId;
        } else {
          surfaceTool.roofLevelId = sessionState.activeLevelId;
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
      final scene = sessionState.scene;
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
}
