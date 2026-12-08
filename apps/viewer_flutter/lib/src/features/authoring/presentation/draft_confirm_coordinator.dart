import 'package:flutter/foundation.dart';

import '../../../core/application/engine/viewer_project_session.dart';
import '../../../core/application/render_scene/render_scene_models.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../viewer/presentation/workspace/workspace_session_state.dart';
import '../application/authoring_command_service.dart';
import '../application/geometry/surface_authoring_geometry.dart';
import '../application/unified_scene_mutation_coordinator.dart';
import 'authoring_workspace_bridge.dart';
import 'tools/level_tool_controller.dart';
import 'tools/opening_tool_controller.dart';
import 'tools/stair_tool_controller.dart';
import 'tools/surface_tool_controller.dart';
import 'tools/trim_extend_tool_controller.dart';
import 'tools/wall_tool_controller.dart';
import 'viewer_draft_session_controller.dart';

/// Coordinates `canConfirm`, `confirmDraft`, and `cancelDraft` across all
/// authoring modes.
class DraftConfirmCoordinator {
  const DraftConfirmCoordinator({
    required this.bridge,
    required this.hub,
  });

  final AuthoringWorkspaceBridge bridge;
  final AuthoringCoordinatorHub hub;

  ViewerWorkspaceUiController get uiController => bridge.uiController;
  WorkspaceSessionState get sessionState => bridge.sessionState;
  ViewerDraftSessionController get draftSession => bridge.draftSession;
  WallToolController get wallTool => bridge.wallTool;
  LevelToolController get levelTool => bridge.levelTool;
  OpeningToolController get openingTool => bridge.openingTool;
  SurfaceToolController get surfaceTool => bridge.surfaceTool;
  StairToolController get stairTool => bridge.stairTool;
  TrimExtendToolController get trimTool => bridge.trimTool;
  RenderSceneViewportController get viewportController =>
      bridge.viewportController;
  AuthoringCommandService get authoringCommands => bridge.authoringCommands;
  UnifiedSceneMutationCoordinator get mutationCoordinator =>
      bridge.mutationCoordinator;
  bool Function() get isMounted => bridge.isMounted;
  bool isEngineBacked() => bridge.isEngineBacked;
  ViewerEngineSession? getEngineRepository() => bridge.engineRepository;
  RenderSceneObject? selectedObject(RenderScene? scene) =>
      hub.state.selectedObject(scene);
  Future<void> setInteractionMode(RenderSceneInteractionMode mode) =>
      hub.state.setInteractionMode(mode);
  Future<void> clearDraft() => hub.state.clearDraft();
  Future<void> commitLevelDraft() => hub.moveStart.commitLevelDraft();
  Future<void> commitStairDraft() => hub.stair.commitDraft();
  Future<void> commitOpeningDraft(
    RenderScene scene,
    RenderSceneObject hostWall,
  ) =>
      hub.surfaceEditing.commitOpeningDraft(scene, hostWall);
  Future<void> commitTrimExtend() => hub.wallEditing.commitTrimExtend();
  Future<void> commitRoomPlacement({RenderScenePoint? point}) =>
      hub.room.commitPlacement(
        point: point,
        context: isMounted() ? bridge.getContext() : null,
      );
  Future<void> commitEditingSurfaceBoundary() =>
      hub.surfaceEditing.commitEditingSurfaceBoundary();
  Future<void> commitSectionDraft(
    RenderScenePoint start,
    RenderScenePoint end,
  ) =>
      bridge.commitSectionDraft(
        start,
        end,
        context: isMounted() ? bridge.getContext() : null,
      );
  Future<RenderSceneLoadResult> setWallAxisKeepingJoins({
    required RenderSceneObject wall,
    required RenderScenePoint start,
    required RenderScenePoint end,
  }) =>
      hub.wallEditing.setWallAxisKeepingJoins(
        wall: wall,
        start: start,
        end: end,
      );
  List<RenderScenePoint>? roomPolygonForPickedWalls(
    RenderScene scene,
    Set<int> wallIds,
  ) =>
      hub.surfaceEditing.roomPolygonForPickedWalls(scene, wallIds);
  List<RenderScenePoint> surfaceProfilePointsForCommit() =>
      hub.surfaceEditing.surfaceProfilePointsForCommit();
  int surfaceTargetKind() => hub.wallEditing.surfaceTargetKind();
  String surfaceKindLabel() => hub.wallEditing.surfaceKindLabel();
  double levelElevationForActiveSurface(RenderScene scene) =>
      hub.surfaceEditing.levelElevationForActiveSurface(scene);
  Future<void> applyEngineSceneResult(
    RenderSceneLoadResult result, {
    required String message,
    int? revealElementId,
    int? selectElementId,
  }) =>
      hub.state.applyEngineSceneResult(
        result,
        message: message,
        revealElementId: revealElementId,
        selectElementId: selectElementId,
      );
  Future<void> applySceneChange(
    RenderScene scene, {
    required String message,
    bool authoritative = true,
    int? revealElementId,
    int? selectElementId,
  }) =>
      hub.state.applySceneChange(
        scene,
        message: message,
        authoritative: authoritative,
        revealElementId: revealElementId,
        selectElementId: selectElementId,
      );
  void Function(VoidCallback fn) get notifyState => bridge.notifyState;

  bool get canConfirm {
    final scene = sessionState.scene;
    switch (draftSession.interactionMode) {
      case RenderSceneInteractionMode.select:
        return false;
      case RenderSceneInteractionMode.addWall:
      case RenderSceneInteractionMode.addBeam:
        return wallTool.hasStart;
      case RenderSceneInteractionMode.addColumn:
        return false;
      case RenderSceneInteractionMode.addLevel:
        return levelTool.hasDraft;
      case RenderSceneInteractionMode.moveLevel:
        return draftSession.draftMoveLevelId != null &&
            draftSession.draftWallStart != null &&
            draftSession.draftWallEnd != null;
      case RenderSceneInteractionMode.addDoor:
      case RenderSceneInteractionMode.addWindow:
      case RenderSceneInteractionMode.addWallOpening:
      case RenderSceneInteractionMode.moveOpening:
        final openingDraft = viewportController.draftOpening;
        final selectedWall = selectedObject(scene)?.kindKey == 'wall';
        final selectedOpening = selectedObject(scene)?.kindKey == 'door' ||
            selectedObject(scene)?.kindKey == 'window' ||
            selectedObject(scene)?.kindKey == 'opening';
        return openingDraft != null &&
            openingDraft.valid &&
            (openingTool.hostWall != null || selectedWall || selectedOpening);
      case RenderSceneInteractionMode.moveWall:
        final start = draftSession.draftWallStart;
        final end = draftSession.draftWallEnd;
        final target = draftSession.draftMoveTarget ?? selectedObject(scene);
        return target?.kindKey == 'wall' && start != null && end != null;
      case RenderSceneInteractionMode.trimExtend:
        return trimTool.isReady;
      case RenderSceneInteractionMode.addRoom:
        return draftSession.draftRoomValid && draftSession.draftRoom != null;
      case RenderSceneInteractionMode.addFloor:
      case RenderSceneInteractionMode.addSlab:
      case RenderSceneInteractionMode.addCeiling:
      case RenderSceneInteractionMode.addRoof:
        if (surfaceTool.drawMode == RenderSceneSurfaceDrawMode.pickWalls) {
          final draft = viewportController.draftSurface;
          return surfaceTool.wallIds.length >= 3 &&
              draft != null &&
              draft.closed &&
              draft.points.length >= 3;
        }
        if (surfaceTool.drawMode == RenderSceneSurfaceDrawMode.polyline) {
          if (draftSession.editingSurfaceTarget != null) {
            return surfaceTool.points.length >= 3;
          }
          return SurfaceAuthoringGeometry.isValidBoundary(
            surfaceTool.points,
            closed: surfaceTool.boundaryClosed,
          );
        }
        if (surfaceTool.drawMode == RenderSceneSurfaceDrawMode.autoRoom) {
          return false;
        }
        if (surfaceTool.wallIds.length >= 3) {
          return true;
        }
        final start = surfaceTool.start;
        final end = surfaceTool.end;
        if (start == null || end == null) return false;
        return SurfaceAuthoringGeometry.isUsableRectangle(start, end);
      case RenderSceneInteractionMode.addStair:
        return stairTool.hasCompleteLayout || stairTool.canAutoGenerateLayout;
      case RenderSceneInteractionMode.addSection:
        final start = draftSession.draftSectionStart;
        final end = draftSession.draftSectionEnd;
        return start != null && end != null && start.distanceTo(end) >= 0.3;
      case RenderSceneInteractionMode.addCamera:
        final eye = draftSession.draftCameraEye;
        final target = draftSession.draftCameraTarget;
        return eye != null && target != null && eye.distanceTo(target) >= 0.3;
    }
  }

  Future<void> confirmDraft() async {
    final scene = sessionState.scene;
    if (scene == null) return;

    switch (draftSession.interactionMode) {
      case RenderSceneInteractionMode.select:
        return;
      case RenderSceneInteractionMode.addWall:
      case RenderSceneInteractionMode.addBeam:
        await clearDraft();
        await setInteractionMode(RenderSceneInteractionMode.select);
        notifyState(() {
          uiController.editStatusMessage =
              draftSession.interactionMode == RenderSceneInteractionMode.addBeam
                  ? 'Beam drawing finished.'
                  : 'Wall drawing finished.';
        });
        return;
      case RenderSceneInteractionMode.addColumn:
        await clearDraft();
        await setInteractionMode(RenderSceneInteractionMode.select);
        return;
      case RenderSceneInteractionMode.addLevel:
        await commitLevelDraft();
        return;
      case RenderSceneInteractionMode.addStair:
        await commitStairDraft();
        return;
      case RenderSceneInteractionMode.moveLevel:
        final levelId = draftSession.draftMoveLevelId;
        final end = draftSession.draftWallEnd;
        if (levelId == null || end == null) {
          notifyState(() {
            uiController.editStatusMessage = 'Move level preview is not ready.';
          });
          return;
        }
        await mutationCoordinator.execute(
          scene: scene,
          message:
              'Level elevation updated to ${sessionState.units.formatLength(end.z)}.',
          engineAction: (commands) => commands.moveLevelElevation(
            levelId: levelId,
            elevationMeters: end.z,
          ),
        );
        await clearDraft();
        return;
      case RenderSceneInteractionMode.addDoor:
      case RenderSceneInteractionMode.addWindow:
      case RenderSceneInteractionMode.addWallOpening:
        final hostWall = openingTool.hostWall ?? selectedObject(scene);
        if (hostWall == null || hostWall.kindKey != 'wall') {
          notifyState(() {
            uiController.editStatusMessage = 'Select a wall first.';
          });
          return;
        }
        await commitOpeningDraft(scene, hostWall);
        if (draftSession.interactionMode ==
            RenderSceneInteractionMode.addWallOpening) {
          await setInteractionMode(RenderSceneInteractionMode.select);
        }
        return;
      case RenderSceneInteractionMode.moveWall:
        final wall = draftSession.draftMoveTarget ?? selectedObject(scene);
        final start = draftSession.draftWallStart;
        final end = draftSession.draftWallEnd;
        if (wall == null ||
            wall.kindKey != 'wall' ||
            start == null ||
            end == null) {
          notifyState(() {
            uiController.editStatusMessage = 'Move wall preview is not ready.';
          });
          return;
        }
        if (wall.elementId != null) {
          await mutationCoordinator.execute(
            scene: scene,
            message: 'Wall moved.',
            engineAction: (_) => setWallAxisKeepingJoins(
              wall: wall,
              start: start,
              end: end,
            ),
          );
        }
        await clearDraft();
        return;
      case RenderSceneInteractionMode.moveOpening:
        final opening = draftSession.draftMoveTarget ?? selectedObject(scene);
        if (opening == null ||
            (opening.kindKey != 'door' && opening.kindKey != 'window')) {
          notifyState(() {
            uiController.editStatusMessage =
                'Move opening preview is not ready.';
          });
          return;
        }
        if (opening.elementId != null) {
          await mutationCoordinator.execute(
            scene: scene,
            message: '${prettySceneKind(opening.kind)} moved.',
            engineAction: (commands) => commands.updateOpening(
              object: opening,
              offsetMeters: openingTool.offsetMeters,
              widthMeters: openingTool.widthMeters,
              heightMeters: openingTool.heightMeters,
              sillHeightMeters: openingTool.sillHeightMeters,
            ),
          );
        }
        await clearDraft();
        return;
      case RenderSceneInteractionMode.trimExtend:
        await commitTrimExtend();
        return;
      case RenderSceneInteractionMode.addRoom:
        await commitRoomPlacement();
        return;
      case RenderSceneInteractionMode.addFloor:
      case RenderSceneInteractionMode.addSlab:
      case RenderSceneInteractionMode.addCeiling:
      case RenderSceneInteractionMode.addRoof:
        await _confirmSurfaceDraft(scene);
        return;
      case RenderSceneInteractionMode.addSection:
        final start = draftSession.draftSectionStart;
        final end = draftSession.draftSectionEnd;
        if (start != null && end != null && start.distanceTo(end) >= 0.3) {
          await commitSectionDraft(start, end);
        }
        return;
      case RenderSceneInteractionMode.addCamera:
        return;
    }
  }

  List<RenderScenePoint>? _resolvePickedWallSurfacePolygon(RenderScene scene) =>
      SurfaceAuthoringGeometry.wallBoundaryPolygon(
        scene,
        surfaceTool.wallIds,
        toleranceMeters: 0.45,
      ) ??
      SurfaceAuthoringGeometry.wallBoundaryPolygon(
        scene,
        surfaceTool.wallIds,
        toleranceMeters: 1.5,
      ) ??
      roomPolygonForPickedWalls(scene, surfaceTool.wallIds.toSet());

  Future<void> _confirmSurfaceDraft(RenderScene scene) async {
    if (draftSession.editingSurfaceTarget != null) {
      await commitEditingSurfaceBoundary();
      return;
    }
    final activeLevelId = sessionState.activeLevelId;
    if (isEngineBacked() &&
        getEngineRepository() != null &&
        activeLevelId != null) {
      final mode = draftSession.interactionMode;
      final targetKind = surfaceTargetKind();
      final assemblyId = await surfaceTool.resolveDefaultAssemblyId(
        mode,
        authoringCommands,
      );
      if (surfaceTool.drawMode == RenderSceneSurfaceDrawMode.autoRoom) {
        notifyState(() {
          uiController.editStatusMessage =
              'Tap a room to create ${surfaceKindLabel()} automatically.';
        });
        return;
      }
      final isPickWalls =
          surfaceTool.drawMode == RenderSceneSurfaceDrawMode.pickWalls;
      final rawWallPolygon =
          isPickWalls ? _resolvePickedWallSurfacePolygon(scene) : null;
      final pickedWallProfile = viewportController.draftSurface;
      final resolvedPickPolygon = isPickWalls
          ? (rawWallPolygon ??
              pickedWallProfile?.points ??
              const <RenderScenePoint>[])
          : const <RenderScenePoint>[];
      if (isPickWalls &&
          resolvedPickPolygon.length < 3 &&
          surfaceTool.wallIds.length < 3) {
        notifyState(() {
          uiController.editStatusMessage =
              'The picked wall loop is not closed. All walls must form one continuous blue contour.';
        });
        return;
      }
      try {
        var result = await authoringCommands.createProfile(
          targetKind: targetKind,
          draftMode: isPickWalls
              ? 2
              : surfaceTool.drawMode == RenderSceneSurfaceDrawMode.rectangle
                  ? 1
                  : 0,
          levelId: (mode == RenderSceneInteractionMode.addRoof
                  ? surfaceTool.roofLevelId
                  : null) ??
              activeLevelId,
          points: resolvedPickPolygon.isNotEmpty
              ? resolvedPickPolygon
              : surfaceProfilePointsForCommit(),
          wallIds: isPickWalls
              ? surfaceTool.wallIds.toList(growable: false)
              : const <int>[],
          closed: true,
          thicknessMeters: surfaceTool.thicknessMeters,
          heightMeters: surfaceTool.heightMeters,
          verticalOffsetMeters: (mode == RenderSceneInteractionMode.addFloor ||
                  mode == RenderSceneInteractionMode.addSlab)
              ? surfaceTool.floorTopMeters
              : mode == RenderSceneInteractionMode.addCeiling
                  ? surfaceTool.ceilingOffsetMeters
                  : 0.0,
          assemblyId: assemblyId,
          roofType: 0,
        );
        final createdId = authoringCommands.lastCreatedElementId;
        if (createdId != null && mode == RenderSceneInteractionMode.addRoof) {
          try {
            result = await authoringCommands.updateRoofProperties(
              roofId: createdId,
              roofType: surfaceTool.roofType,
              slopeDegrees:
                  surfaceTool.roofType == 0 ? null : surfaceTool.roofSlopeDegrees,
              overhangMeters: surfaceTool.roofOverhangMeters,
            );
          } catch (_) {
            result = await authoringCommands.updateRoofProperties(
              roofId: createdId,
              roofType: 0,
              slopeDegrees: null,
              overhangMeters: surfaceTool.roofOverhangMeters,
            );
          }
        }
        final created =
            createdId == null ? null : result.scene?.objectById(createdId);
        if (created == null) {
          throw StateError(
            'Engine ${surfaceKindLabel()} yaratganini tasdiqlamadi.',
          );
        }
        await applyEngineSceneResult(
          result,
          message: '${surfaceKindLabel()} #$createdId created.',
        );
        await viewportController.selectElement(createdId.toString());
        await viewportController.highlightElement(createdId.toString());
        await clearDraft();
      } catch (error) {
        if (!isMounted()) return;
        notifyState(() {
          uiController.editStatusMessage =
              '${surfaceKindLabel()} could not be created: $error';
          uiController.statusMessage = uiController.editStatusMessage;
        });
      }
      return;
    }

    notifyState(() {
      uiController.editStatusMessage =
          '${surfaceKindLabel()} creation requires the C++ native engine.';
    });
  }

  Future<void> cancelDraft() async {
    await clearDraft();
    notifyState(() {
      uiController.editStatusMessage = 'Draft canceled.';
      uiController.statusMessage = uiController.editStatusMessage;
    });
  }
}
