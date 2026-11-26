import 'package:flutter/foundation.dart';

import '../../../core/application/engine/viewer_engine_contracts.dart';
import '../../../core/application/engine/viewer_project_session.dart';
import '../../../core/application/render_scene/render_scene_models.dart';
import '../../../core/domain/units/project_unit_settings.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../application/authoring_command_service.dart';
import '../application/geometry/surface_authoring_geometry.dart';
import '../application/scene/render_scene_editor.dart';
import '../application/unified_scene_mutation_coordinator.dart';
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
    required this.uiController,
    required this.draftSession,
    required this.wallTool,
    required this.levelTool,
    required this.openingTool,
    required this.surfaceTool,
    required this.stairTool,
    required this.trimTool,
    required this.viewportController,
    required this.authoringCommands,
    required this.mutationCoordinator,
    required this.isMounted,
    required this.getScene,
    required this.isEngineBacked,
    required this.getEngineRepository,
    required this.getActiveLevelId,
    required this.getUnits,
    required this.selectedObject,
    required this.setInteractionMode,
    required this.clearDraft,
    required this.commitLevelDraft,
    required this.commitStairDraft,
    required this.commitOpeningDraft,
    required this.commitTrimExtend,
    required this.commitRoomPlacement,
    required this.commitEditingSurfaceBoundary,
    required this.commitSectionDraft,
    required this.setWallAxisKeepingJoins,
    required this.roomPolygonForPickedWalls,
    required this.surfaceProfilePointsForCommit,
    required this.surfaceTargetKind,
    required this.surfaceKindLabel,
    required this.levelElevationForActiveSurface,
    required this.applyEngineSceneResult,
    required this.applySceneChange,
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
  final AuthoringCommandService authoringCommands;
  final UnifiedSceneMutationCoordinator mutationCoordinator;
  final bool Function() isMounted;
  final RenderScene? Function() getScene;
  final bool Function() isEngineBacked;
  final ViewerEngineSession? Function() getEngineRepository;
  final int? Function() getActiveLevelId;
  final ProjectUnitSettings Function() getUnits;
  final RenderSceneObject? Function(RenderScene? scene) selectedObject;
  final Future<void> Function(RenderSceneInteractionMode mode) setInteractionMode;
  final Future<void> Function() clearDraft;
  final Future<void> Function() commitLevelDraft;
  final Future<void> Function() commitStairDraft;
  final Future<void> Function(RenderScene scene, RenderSceneObject hostWall)
      commitOpeningDraft;
  final Future<void> Function() commitTrimExtend;
  final Future<void> Function() commitRoomPlacement;
  final Future<void> Function() commitEditingSurfaceBoundary;
  final Future<void> Function(RenderScenePoint start, RenderScenePoint end)
      commitSectionDraft;
  final Future<RenderSceneLoadResult> Function({
    required RenderSceneObject wall,
    required RenderScenePoint start,
    required RenderScenePoint end,
  }) setWallAxisKeepingJoins;
  final List<RenderScenePoint>? Function(RenderScene scene, Set<int> wallIds)
      roomPolygonForPickedWalls;
  final List<RenderScenePoint> Function() surfaceProfilePointsForCommit;
  final int Function() surfaceTargetKind;
  final String Function() surfaceKindLabel;
  final double Function(RenderScene scene) levelElevationForActiveSurface;
  final Future<void> Function(
    RenderSceneLoadResult result, {
    required String message,
  }) applyEngineSceneResult;
  final Future<void> Function(
    RenderScene scene, {
    required String message,
  }) applySceneChange;
  final void Function(VoidCallback fn) notifyState;

  bool get canConfirm {
    final scene = getScene();
    switch (draftSession.interactionMode) {
      case RenderSceneInteractionMode.select:
        return false;
      case RenderSceneInteractionMode.addWall:
        return wallTool.hasStart;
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
            selectedObject(scene)?.kindKey == 'window';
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
    }
  }

  Future<void> confirmDraft() async {
    final scene = getScene();
    if (scene == null) return;

    switch (draftSession.interactionMode) {
      case RenderSceneInteractionMode.select:
        return;
      case RenderSceneInteractionMode.addWall:
        await clearDraft();
        await setInteractionMode(RenderSceneInteractionMode.select);
        notifyState(() {
          uiController.editStatusMessage = 'Wall drawing finished.';
        });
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
              'Level elevation updated to ${getUnits().formatLength(end.z)}.',
          engineAction: (commands) => commands.moveLevelElevation(
            levelId: levelId,
            elevationMeters: end.z,
          ),
          fallbackAction: (current) => RenderSceneEditor.setLevelElevation(
            scene: current,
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
            fallbackAction: (current) => RenderSceneEditor.setWallAxis(
              scene: current,
              wall: wall,
              start: start,
              end: end,
            ),
          );
        } else {
          final nextScene = RenderSceneEditor.setWallAxis(
            scene: scene,
            wall: wall,
            start: start,
            end: end,
          );
          await applySceneChange(nextScene, message: 'Wall moved.');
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
            fallbackAction: (current) => RenderSceneEditor.moveOpening(
              scene: current,
              opening: opening,
              offsetMeters: openingTool.offsetMeters,
            ),
          );
        } else {
          final nextScene = RenderSceneEditor.moveOpening(
            scene: scene,
            opening: opening,
            offsetMeters: openingTool.offsetMeters,
          );
          await applySceneChange(
            nextScene,
            message: '${prettySceneKind(opening.kind)} moved.',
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

  RenderScene _buildFallbackSurfaceFromPolygon(
    RenderScene scene,
    List<RenderScenePoint> polygon,
  ) {
    final activeLevelId = getActiveLevelId();
    switch (draftSession.interactionMode) {
      case RenderSceneInteractionMode.addFloor:
        return RenderSceneEditor.addFloorFromPolygon(
          scene: scene,
          polygon: polygon,
          thicknessMeters: surfaceTool.thicknessMeters,
          topElevationMeters: surfaceTool.floorTopMeters,
          levelId: activeLevelId,
        );
      case RenderSceneInteractionMode.addCeiling:
        return RenderSceneEditor.addCeilingFromPolygon(
          scene: scene,
          polygon: polygon,
          thicknessMeters: surfaceTool.thicknessMeters,
          heightMeters: surfaceTool.ceilingOffsetMeters,
          levelId: activeLevelId,
        );
      default:
        final roofLevelId = surfaceTool.roofLevelId ?? activeLevelId;
        return RenderSceneEditor.addRoofFromPolygon(
          scene: scene,
          polygon: polygon,
          thicknessMeters: surfaceTool.thicknessMeters,
          baseElevationMeters:
              scene.levelById(roofLevelId)?.elevationMeters ??
                  levelElevationForActiveSurface(scene),
          levelId: roofLevelId,
          roofType: surfaceTool.roofType,
          slopeDegrees:
              surfaceTool.roofType == 0 ? null : surfaceTool.roofSlopeDegrees,
          overhangMeters: surfaceTool.roofOverhangMeters,
        );
    }
  }

  RenderScene _buildFallbackSurfaceFromBounds(
    RenderScene scene,
    RenderSceneBounds bounds,
  ) {
    final activeLevelId = getActiveLevelId();
    switch (draftSession.interactionMode) {
      case RenderSceneInteractionMode.addFloor:
        return RenderSceneEditor.addFloorFromBounds(
          scene: scene,
          bounds: bounds,
          thicknessMeters: surfaceTool.thicknessMeters,
          topElevationMeters: surfaceTool.floorTopMeters,
          levelId: activeLevelId,
        );
      case RenderSceneInteractionMode.addCeiling:
        return RenderSceneEditor.addCeilingFromBounds(
          scene: scene,
          bounds: bounds,
          thicknessMeters: surfaceTool.thicknessMeters,
          heightMeters: surfaceTool.ceilingOffsetMeters,
          levelId: activeLevelId,
        );
      default:
        final roofLevelId = surfaceTool.roofLevelId ?? activeLevelId;
        return RenderSceneEditor.addRoofFromBounds(
          scene: scene,
          bounds: bounds,
          thicknessMeters: surfaceTool.thicknessMeters,
          baseElevationMeters:
              scene.levelById(roofLevelId)?.elevationMeters ??
                  levelElevationForActiveSurface(scene),
          levelId: roofLevelId,
          roofType: surfaceTool.roofType,
          slopeDegrees:
              surfaceTool.roofType == 0 ? null : surfaceTool.roofSlopeDegrees,
          overhangMeters: surfaceTool.roofOverhangMeters,
        );
    }
  }

  Future<void> _confirmSurfaceDraft(RenderScene scene) async {
    if (draftSession.editingSurfaceTarget != null) {
      await commitEditingSurfaceBoundary();
      return;
    }
    final activeLevelId = getActiveLevelId();
    if (isEngineBacked() &&
        getEngineRepository() != null &&
        activeLevelId != null) {
      final mode = draftSession.interactionMode;
      final targetKind = surfaceTargetKind();
      final assemblyId = mode == RenderSceneInteractionMode.addRoof
          ? (surfaceTool.roofAssemblyId != 0
              ? surfaceTool.roofAssemblyId
              : (await authoringCommands.defaultAssemblyId('Roof') ?? 0))
          : mode == RenderSceneInteractionMode.addFloor &&
                  surfaceTool.floorAssemblyId != 0
              ? surfaceTool.floorAssemblyId
              : (await authoringCommands.defaultAssemblyId(
                    mode == RenderSceneInteractionMode.addFloor
                        ? 'Floor'
                        : 'Ceiling',
                  ) ??
                  0);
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
          verticalOffsetMeters: mode == RenderSceneInteractionMode.addFloor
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

    late final RenderScene nextScene;
    if (surfaceTool.drawMode == RenderSceneSurfaceDrawMode.pickWalls) {
      final polygon = _resolvePickedWallSurfacePolygon(scene);
      if (polygon == null || polygon.length < 3) {
        notifyState(() {
          uiController.editStatusMessage =
              'Pick all connected boundary walls until the blue outline closes. Bounding rectangle ishlatilmaydi.';
        });
        return;
      }
      nextScene = _buildFallbackSurfaceFromPolygon(scene, polygon);
      if (identical(nextScene, scene)) {
        notifyState(() {
          uiController.editStatusMessage = 'Closed wall loop topilmadi.';
        });
        return;
      }
    } else if (surfaceTool.drawMode == RenderSceneSurfaceDrawMode.polyline) {
      final polygon = surfaceProfilePointsForCommit();
      if (!SurfaceAuthoringGeometry.isValidBoundary(
        polygon,
        closed: surfaceTool.boundaryClosed,
      )) {
        notifyState(() {
          uiController.editStatusMessage =
              SurfaceAuthoringGeometry.boundaryValidationMessage(
            polygon,
            closed: surfaceTool.boundaryClosed,
          );
        });
        return;
      }
      nextScene = _buildFallbackSurfaceFromPolygon(scene, polygon);
      if (identical(nextScene, scene)) {
        notifyState(() {
          uiController.editStatusMessage =
              '${surfaceKindLabel()} boundary could not be created.';
        });
        return;
      }
    } else {
      final start = surfaceTool.start;
      final end = surfaceTool.end;
      if (start == null || end == null) {
        notifyState(() {
          uiController.editStatusMessage =
              'Draw a rectangle first, or multi-select walls.';
        });
        return;
      }
      final bounds = SurfaceAuthoringGeometry.rectangleBounds(start, end);
      if (bounds == null) {
        notifyState(() {
          uiController.editStatusMessage = 'Surface rectangle juda kichik.';
        });
        return;
      }
      nextScene = _buildFallbackSurfaceFromBounds(scene, bounds);
    }

    await applySceneChange(
      nextScene,
      message: '${surfaceKindLabel()} created.',
    );
    final created = nextScene.objects.isNotEmpty ? nextScene.objects.last : null;
    if (created != null) {
      await viewportController.selectElement(created.elementId?.toString());
      await viewportController.highlightElement(created.elementId?.toString());
    }
    await clearDraft();
  }

  Future<void> cancelDraft() async {
    await clearDraft();
    notifyState(() {
      uiController.editStatusMessage = 'Draft canceled.';
      uiController.statusMessage = uiController.editStatusMessage;
    });
  }
}
