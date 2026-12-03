import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/application/engine/viewer_project_session.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/application/render_scene/render_scene_room_analysis.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../../viewer/presentation/workspace/workspace_session_state.dart';
import '../../application/authoring_command_service.dart';
import '../../application/scene/render_scene_editor.dart';
import '../viewer_draft_session_controller.dart';
import 'surface_tool_controller.dart';

/// Handles tap interactions for Auto Room, Pick Walls, Polyline, and Rectangle
/// floor/ceiling/roof surface authoring modes.
class SurfaceTapViewportHandler {
  const SurfaceTapViewportHandler({
    required this.uiController,
    required this.sessionState,
    required this.draftSession,
    required this.surfaceTool,
    required this.viewportController,
    required this.authoringCommands,
    required this.isMounted,
    required this.getSnapDraftToGrid,
    required this.isEngineBacked,
    required this.getEngineRepository,
    required this.selectObject,
    required this.snapPoint,
    required this.findWallNearPlanPoint,
    required this.applyEngineSceneResult,
    required this.applySceneChange,
    required this.clearDraft,
    required this.resolvePlanPick,
    required this.beginSurfaceBoundarySegment,
    required this.commitSurfaceBoundarySegment,
    required this.confirmDraft,
    required this.syncSurfaceDraftFromWalls,
    required this.syncSurfaceDraftPreview,
    required this.handleBoundaryEditDragStart,
    required this.handleBoundaryEditDragEnd,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final WorkspaceSessionState sessionState;
  final ViewerDraftSessionController draftSession;
  final SurfaceToolController surfaceTool;
  final RenderSceneViewportController viewportController;
  final AuthoringCommandService authoringCommands;
  final bool Function() isMounted;
  final bool Function() getSnapDraftToGrid;
  final bool Function() isEngineBacked;
  final ViewerEngineSession? Function() getEngineRepository;
  final Future<void> Function(RenderSceneObject object) selectObject;
  final RenderScenePoint Function(RenderScenePoint point) snapPoint;
  final RenderSceneObject? Function(
    RenderScene scene,
    RenderScenePoint point, {
    double toleranceMeters,
  }) findWallNearPlanPoint;
  final Future<void> Function(
    RenderSceneLoadResult result, {
    required String message,
  }) applyEngineSceneResult;
  final Future<void> Function(RenderScene scene, {required String message})
      applySceneChange;
  final Future<void> Function() clearDraft;
  final RenderSceneObject? Function(
    RenderScenePoint point,
    Set<String> kinds,
    double tolerance,
  ) resolvePlanPick;
  final void Function(RenderScenePoint start) beginSurfaceBoundarySegment;
  final Future<void> Function(RenderScenePoint? point)
      commitSurfaceBoundarySegment;
  final Future<void> Function() confirmDraft;
  final void Function(RenderScene scene) syncSurfaceDraftFromWalls;
  final void Function() syncSurfaceDraftPreview;
  final void Function(RenderScenePoint rawPoint) handleBoundaryEditDragStart;
  final void Function() handleBoundaryEditDragEnd;
  final void Function(VoidCallback fn) notifyState;

  String surfaceKindKey() {
    return switch (draftSession.interactionMode) {
      RenderSceneInteractionMode.addFloor => 'floor',
      RenderSceneInteractionMode.addSlab => 'slab',
      RenderSceneInteractionMode.addCeiling => 'ceiling',
      RenderSceneInteractionMode.addRoof => 'roof',
      _ => 'surface',
    };
  }

  String surfaceKindLabel() {
    return switch (draftSession.interactionMode) {
      RenderSceneInteractionMode.addFloor => 'floor',
      RenderSceneInteractionMode.addSlab => 'slab',
      RenderSceneInteractionMode.addCeiling => 'ceiling',
      RenderSceneInteractionMode.addRoof => 'roof',
      _ => 'surface',
    };
  }

  int surfaceTargetKind() {
    return switch (draftSession.interactionMode) {
      RenderSceneInteractionMode.addFloor ||
      RenderSceneInteractionMode.addSlab =>
        1,
      RenderSceneInteractionMode.addCeiling => 2,
      RenderSceneInteractionMode.addRoof => 3,
      _ => 1,
    };
  }

  bool get _surfaceSupportsRoomAutoPick =>
      draftSession.interactionMode == RenderSceneInteractionMode.addFloor ||
      draftSession.interactionMode == RenderSceneInteractionMode.addSlab ||
      draftSession.interactionMode == RenderSceneInteractionMode.addCeiling;

  Future<void> handleSurfaceTap(
    RenderScene scene,
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) async {
    if (surfaceTool.drawMode == RenderSceneSurfaceDrawMode.autoRoom &&
        _surfaceSupportsRoomAutoPick) {
      await _handleAutoRoomTap(scene, tappedObject, modelPoint);
      return;
    }

    if (surfaceTool.drawMode == RenderSceneSurfaceDrawMode.pickWalls) {
      await _handlePickWallsTap(scene, tappedObject, modelPoint);
      return;
    }

    if (modelPoint == null) {
      notifyState(() {
        uiController.editStatusMessage =
            'Tap plan area to draw ${surfaceKindLabel()} boundary.';
      });
      return;
    }

    if (surfaceTool.drawMode == RenderSceneSurfaceDrawMode.polyline) {
      await _handlePolylineTap(modelPoint);
      return;
    }

    await _handleRectangleTap(modelPoint);
  }

  Future<void> _handleAutoRoomTap(
    RenderScene scene,
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) async {
    var detectedScene = RenderSceneRoomDetector.detectRooms(scene);
    final repository = getEngineRepository();
    if (isEngineBacked() && repository != null) {
      try {
        final detected = await authoringCommands.detectRooms();
        if (detected.scene != null) {
          detectedScene = detected.scene!;
        }
      } catch (_) {}
    }
    var room = tappedObject?.kindKey == 'room'
        ? tappedObject
        : (modelPoint == null
            ? null
            : RenderSceneEditor.roomContainingPoint(
                detectedScene,
                modelPoint,
                levelId: sessionState.activeLevelId,
              ));
    if (room != null &&
        RenderSceneRoomDetector.roomBoundaryWallIds(room).length < 3 &&
        modelPoint != null) {
      room = RenderSceneEditor.roomContainingPoint(
        detectedScene,
        modelPoint,
        levelId: sessionState.activeLevelId,
      );
    }
    if (room == null) {
      notifyState(() {
        uiController.editStatusMessage =
            'Tap inside a room enclosed by walls. Auto Room will find it.';
      });
      return;
    }
    final boundaryWallIds = RenderSceneRoomDetector.roomBoundaryWallIds(room);
    final polygon = RenderSceneEditor.roomBoundaryPolygon(detectedScene, room);
    if (isEngineBacked() &&
        repository != null &&
        sessionState.activeLevelId != null &&
        boundaryWallIds.length >= 3 &&
        polygon != null &&
        polygon.length >= 3) {
      final assemblyId = await surfaceTool.resolveDefaultAssemblyId(
        draftSession.interactionMode,
        authoringCommands,
      );
      try {
        final result = await authoringCommands.createProfile(
          targetKind: surfaceTargetKind(),
          draftMode: 3,
          levelId: sessionState.activeLevelId!,
          points: polygon,
          wallIds: const <int>[],
          closed: true,
          thicknessMeters: surfaceTool.thicknessMeters,
          heightMeters: surfaceTool.heightMeters,
          verticalOffsetMeters: (draftSession.interactionMode ==
                      RenderSceneInteractionMode.addFloor ||
                  draftSession.interactionMode ==
                      RenderSceneInteractionMode.addSlab)
              ? surfaceTool.floorTopMeters
              : surfaceTool.ceilingOffsetMeters,
          assemblyId: assemblyId,
        );
        final createdId = authoringCommands.lastCreatedElementId;
        final created =
            createdId == null ? null : result.scene?.objectById(createdId);
        if (created == null) {
          throw StateError(
            'Engine ${surfaceKindLabel()} yaratganini tasdiqlamadi.',
          );
        }
        await applyEngineSceneResult(
          result,
          message: '${surfaceKindLabel()} #$createdId created by Auto Room.',
        );
        await viewportController.selectElement(createdId.toString());
        await viewportController.highlightElement(createdId.toString());
      } catch (error) {
        if (!isMounted()) return;
        notifyState(() {
          uiController.editStatusMessage =
              'Auto Room ${surfaceKindLabel()} yaratolmadi: $error';
          uiController.statusMessage = uiController.editStatusMessage;
        });
        return;
      }
    } else {
      notifyState(() {
        uiController.editStatusMessage =
            '${surfaceKindLabel()} creation requires the C++ native engine.';
      });
    }
    await clearDraft();
  }

  Future<void> _handlePickWallsTap(
    RenderScene scene,
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) async {
    final pick = modelPoint == null
        ? (tappedObject?.kindKey == 'wall' ? tappedObject : null)
        : (findWallNearPlanPoint(
              scene,
              modelPoint,
              toleranceMeters: 0.65,
            ) ??
            (tappedObject?.kindKey == 'wall'
                ? tappedObject
                : resolvePlanPick(
                    modelPoint,
                    const <String>{'wall'},
                    0.65,
                  )));
    if (pick == null || pick.kindKey != 'wall') {
      notifyState(() {
        uiController.editStatusMessage =
            'Tap closer to a wall. Pick Walls does not draw a rectangle.';
      });
      return;
    }
    final wallId = pick.elementId;
    if (wallId == null) return;
    if (surfaceTool.wallIds.contains(wallId)) {
      notifyState(() {
        uiController.editStatusMessage =
            'Wall #$wallId is already selected. Use Undo to remove the last picked wall.';
      });
      await viewportController.highlightElement(wallId.toString());
      return;
    }
    notifyState(() {
      surfaceTool.wallIds.add(wallId);
      surfaceTool.points.clear();
      uiController.editStatusMessage =
          '${surfaceTool.wallIds.length} wall picked for ${surfaceKindLabel()} boundary. Blue walls are selected.';
    });
    await selectObject(pick);
    await viewportController.highlightElement(wallId.toString());
    syncSurfaceDraftFromWalls(scene);
  }

  Future<void> _handlePolylineTap(RenderScenePoint modelPoint) async {
    if (draftSession.editingSurfaceTarget != null) {
      handleBoundaryEditDragStart(modelPoint);
      handleBoundaryEditDragEnd();
      return;
    }
    final hadBoundaryStart = surfaceTool.points.isNotEmpty;
    beginSurfaceBoundarySegment(modelPoint);
    if (hadBoundaryStart) {
      await commitSurfaceBoundarySegment(modelPoint);
    }
  }

  Future<void> _handleRectangleTap(RenderScenePoint modelPoint) async {
    final snapped = getSnapDraftToGrid() ? snapPoint(modelPoint) : modelPoint;

    if (surfaceTool.start == null) {
      notifyState(() {
        surfaceTool.start = snapped;
        surfaceTool.end = snapped;
        surfaceTool.points
          ..clear()
          ..add(snapped);
        surfaceTool.wallIds.clear();
        uiController.editStatusMessage =
            '${surfaceKindLabel()} draft start set. Tap opposite corner to finish rectangle.';
      });
      syncSurfaceDraftPreview();
      return;
    }

    notifyState(() {
      surfaceTool.end = snapped;
      if (surfaceTool.points.length == 1) {
        surfaceTool.points.add(snapped);
      } else {
        surfaceTool.points[1] = snapped;
      }
      uiController.editStatusMessage = '${surfaceKindLabel()} rectangle ready.';
    });
    syncSurfaceDraftPreview();
    await confirmDraft();
  }
}
