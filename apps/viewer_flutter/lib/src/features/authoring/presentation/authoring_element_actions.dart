import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/application/engine/viewer_project_session.dart';
import '../../../core/application/render_scene/render_scene_models.dart';
import '../../viewer/domain/view/view_configuration.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../viewer/presentation/workspace/workspace_session_state.dart';
import '../application/authoring_command_service.dart';
import '../application/geometry/surface_authoring_geometry.dart';
import '../application/roof/automatic_flat_roof_planner.dart';
import '../application/scene/render_scene_editor.dart';
import '../application/scene/render_scene_ground_helper.dart';
import 'tools/surface_tool_controller.dart';

/// Handles element-level actions (automatic flat roof, surface draw-mode/undo/
/// close-boundary, rotate, and delete) for [AuthoringStateCoordinator].
class AuthoringElementActions {
  const AuthoringElementActions({
    required this.uiController,
    required this.sessionState,
    required this.surfaceTool,
    required this.viewportController,
    required this.authoringCommands,
    required this.isEngineBacked,
    required this.getEngineRepository,
    required this.syncSurfaceDraftPreview,
    required this.syncSurfaceDraftFromWalls,
    required this.selectedObject,
    required this.applyEngineSceneResult,
    required this.applySceneChange,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final WorkspaceSessionState sessionState;
  final SurfaceToolController surfaceTool;
  final RenderSceneViewportController viewportController;
  final AuthoringCommandService authoringCommands;
  final bool Function() isEngineBacked;
  final ViewerEngineSession? Function() getEngineRepository;
  final void Function() syncSurfaceDraftPreview;
  final void Function(RenderScene scene) syncSurfaceDraftFromWalls;
  final RenderSceneObject? Function(RenderScene? scene) selectedObject;
  final Future<void> Function(
    RenderSceneLoadResult result, {
    required String message,
    int? revealElementId,
    int? selectElementId,
  }) applyEngineSceneResult;
  final Future<void> Function(
    RenderScene nextScene, {
    required String message,
    bool authoritative,
    int? revealElementId,
    int? selectElementId,
  }) applySceneChange;
  final void Function(VoidCallback fn) notifyState;

  Future<void> prepareAutomaticFlatRoof() async {
    final scene = sessionState.scene;
    final baseLevelId = sessionState.activeLevelId;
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

    final polygon = RenderSceneQueries.surfacePolygonForWalls(plan.boundWalls);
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
      sessionState.activeLevelId = plan.roofLevelId;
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
    final scene = sessionState.scene;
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
        uiController.editStatusMessage =
            SurfaceAuthoringGeometry.boundaryValidationMessage(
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

  bool _isReadOnlyContextObject(RenderSceneObject? obj) {
    if (obj == null) return false;
    final underlay = obj.metadata['is_context_underlay']?.toString().toLowerCase();
    final readOnly = obj.metadata['read_only']?.toString().toLowerCase();
    return underlay == 'true' || readOnly == 'true';
  }

  Future<void> rotateSelectedObject({double angleDegrees = 90.0}) async {
    final scene = sessionState.scene;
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
    final editableIds = selectedIds.where((id) {
      final obj = scene.objects.where((o) => o.elementId == id).firstOrNull;
      return !_isReadOnlyContextObject(obj);
    }).toSet();
    if (editableIds.isEmpty) {
      notifyState(() {
        uiController.editStatusMessage =
            "Bog'langan arxitektura foni (Linked) tahrirlanmaydi.";
      });
      return;
    }
    final angleRadians = angleDegrees * math.pi / 180.0;
    if (isEngineBacked() && getEngineRepository() != null) {
      for (final id in editableIds) {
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
          message:
              '${obj != null ? prettySceneKind(obj.kind) : 'Element'} 90° aylantirildi.',
        );
      }
    }
  }

  Future<void> deleteSelectedObject() async {
    final scene = sessionState.scene;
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

    final containsGround =
        selectedIds.contains(RenderSceneGroundHelper.defaultGroundElementId) ||
            scene.objects.any((o) =>
                selectedIds.contains(o.elementId) &&
                (o.kindKey == 'site' || o.metadata['is_ground_plane'] == true));
    if (containsGround) {
      sessionState.groundPlaneDeleted = true;
      sessionState.customGroundPlane = null;
      sessionState.customGroundElevation = null;
      sessionState.customGroundColor = null;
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
                  o.metadata['is_ground_plane'] != true &&
                  !_isReadOnlyContextObject(o))
              .map((o) => o.elementId!)
              .toList(growable: false)
          : selectedIds
              .where(
                  (id) => id != RenderSceneGroundHelper.defaultGroundElementId)
              .toList(growable: false);
      if (idsToDelete.isEmpty && selectedObjects.any(_isReadOnlyContextObject)) {
        notifyState(() {
          uiController.editStatusMessage =
              "Bog'langan arxitektura foni (Linked) o'chirilmaydi.";
        });
        return;
      }
      if (idsToDelete.isNotEmpty &&
          (scene.objects.length >= 64 || viewportController.hasNativeGeometry)) {
        final allRemovedIds = <int>{...idsToDelete};
        for (final obj in scene.objects) {
          final hostId = int.tryParse(
            (obj.metadata['host_wall_id'] ?? obj.metadata['hostWallId'] ?? '')
                .toString(),
          );
          if (hostId != null &&
              idsToDelete.contains(hostId) &&
              obj.elementId != null) {
            allRemovedIds.add(obj.elementId!);
          }
        }
        final deletedCount = await repository.deleteElementsWithoutRefresh(
          elementIds: idsToDelete,
        );
        if (deletedCount > 0) {
          await viewportController.selectElements(const <String>{});
          await viewportController.highlightElement(null);
          final removedNatively =
              await viewportController.removeSceneElements(allRemovedIds);
          if (removedNatively) {
            final nextScene = scene.copyWith(
              objects: scene.objects
                  .where((o) =>
                      o.elementId == null ||
                      !allRemovedIds.contains(o.elementId))
                  .toList(growable: false),
            );
            notifyState(() {
              sessionState.scene = nextScene;
              sessionState.projectHasChanges = true;
              uiController.statusMessage =
                  '${allRemovedIds.length} object(s) deleted.';
              uiController.editStatusMessage =
                  '${allRemovedIds.length} object(s) deleted.';
            });
            return;
          }
          if (sessionState.projectionMode != RenderSceneProjectionMode.topDown) {
            repository.setFullSceneRenderScopePreference(true);
          }
          final result = await repository.currentRenderScene();
          await applyEngineSceneResult(
            result,
            message: '${allRemovedIds.length} object(s) deleted.',
          );
          return;
        }
      }
      if (sessionState.projectionMode != RenderSceneProjectionMode.topDown) {
        repository.setFullSceneRenderScopePreference(true);
      }
      RenderSceneLoadResult? result;
      for (final elementId in idsToDelete) {
        try {
          result = await repository.deleteElement(elementId: elementId);
        } catch (_) {}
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
        nextScene = RenderSceneQueries.deleteObject(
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
}
