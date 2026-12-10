import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../authoring/application/geometry/family_wall_snapping.dart';
import '../../../authoring/application/geometry/plan_sketch_geometry.dart';
import '../../../authoring/application/geometry/surface_authoring_geometry.dart';
import '../../../authoring/application/geometry/wall_authoring_geometry.dart';
import '../../../authoring/application/geometry/datum_guide_editor.dart';
import '../../../authoring/application/scene/render_scene_editor.dart';
import '../../../authoring/application/unified_scene_mutation_coordinator.dart';
import '../../../authoring/presentation/tools/opening_tool_controller.dart';
import '../../../authoring/presentation/tools/stair_tool_controller.dart';
import '../../../authoring/presentation/tools/surface_tool_controller.dart';
import '../../../authoring/presentation/tools/wall_tool_controller.dart';
import '../../../authoring/presentation/viewer_draft_session_controller.dart';
import '../../../elements/application/element_parameter_values.dart';
import '../../../elements/application/parameters/stair_element_parameters.dart';
import '../../../mep/application/mep_network_geometry.dart';
import '../../../structure/domain/structural_presets.dart';
import '../../domain/view/view_configuration.dart';
import '../viewport/render_scene_viewport_controller.dart';
import '../viewport/render_scene_viewport_planar.dart';
import '../viewport/render_scene_viewport_types.dart';
import 'viewer_workspace_ui_controller.dart';
import 'workspace_coordinator_bundle.dart';
import 'workspace_plan_pick_resolver.dart';
import 'workspace_runtime_context.dart';
import 'workspace_select_drag_commit.dart';
import 'workspace_session_state.dart';

/// Coordinates scene secondary-tap context menus, multi-touch surface guard,
/// and pointer drag gestures across authoring and selection modes.
class WorkspaceSceneInteractionCoordinator {
  const WorkspaceSceneInteractionCoordinator({
    required this.runtime,
    required this.bundle,
  });

  final WorkspaceRuntimeContext runtime;
  final WorkspaceCoordinatorBundle bundle;

  ViewerWorkspaceUiController get uiController => runtime.uiController;
  WorkspaceSessionState get sessionState => runtime.sessionState;
  ViewerDraftSessionController get draftSession => runtime.draftSession;
  WallToolController get wallTool => runtime.wallTool;
  OpeningToolController get openingTool => runtime.openingTool;
  StairToolController get stairTool => runtime.stairTool;
  SurfaceToolController get surfaceTool => runtime.surfaceTool;
  RenderSceneViewportController get viewportController =>
      runtime.viewportController;
  UnifiedSceneMutationCoordinator get mutationCoordinator =>
      bundle.mutationCoordinator;
  BuildContext Function() get getContext => runtime.getContext;
  bool Function() get isMounted => runtime.isMounted;
  void Function(VoidCallback fn) get notifyState => runtime.notifyState;
  bool getSnapDraftToGrid() => runtime.snapDraftToGrid;
  bool isSurfaceAuthoring() => runtime.isSurfaceAuthoring;
  bool draftCanConfirm() => bundle.draftConfirmCoordinator.canConfirm;
  RenderSceneObject? selectedObject(RenderScene? scene) =>
      bundle.authoringStateCoordinator.selectedObject(scene);
  Future<void> selectLevel(RenderSceneLevel level) =>
      bundle.authoringStateCoordinator.selectLevel(level);
  Future<void> showEditLevelDialog(RenderSceneLevel level) =>
      bundle.levelCommandsController.showEditLevelDialog(level);
  Future<void> selectObject(RenderSceneObject object) =>
      bundle.authoringStateCoordinator.selectObject(object);
  RenderSceneLevel? pickLevelAtElevation(
    RenderScene scene,
    RenderScenePoint point, {
    double toleranceMeters = 1.4,
  }) =>
      bundle.viewStateCoordinator.policy.pickLevelAtElevation(
        scene,
        point,
        toleranceMeters: toleranceMeters,
      );
  Future<void> setActiveLevel(int levelId) =>
      bundle.viewStateCoordinator.setActiveLevel(levelId);
  Future<void> deleteSelectedObject() =>
      bundle.authoringStateCoordinator.deleteSelectedObject();
  void handleMoveLevelStart(
    RenderScene scene,
    RenderScenePoint? modelPoint, {
    RenderSceneLevel? pickedLevel,
  }) =>
      bundle.moveStartHandlers.handleMoveLevelStart(
        scene,
        modelPoint,
        pickedLevel: pickedLevel,
      );
  Future<void> handleMoveWallTap(
    RenderScene scene,
    RenderSceneObject? wall,
    RenderScenePoint? point,
  ) =>
      bundle.moveStartHandlers.handleMoveWallTap(scene, wall, point);
  Future<void> handleMoveOpeningTap(
    RenderScene scene,
    RenderSceneObject? opening,
    RenderScenePoint? point,
  ) =>
      bundle.wallEditingHandler.handleMoveOpeningTap(scene, opening, point);
  void handleMoveElementStart(
    RenderScene scene,
    RenderSceneObject object,
    RenderScenePoint? point,
  ) =>
      bundle.moveStartHandlers.handleMoveElementStart(scene, object, point);
  RenderScenePoint wallDraftPoint({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
  }) =>
      bundle.surfaceEditingHandler.wallDraftPoint(
        rawPoint: rawPoint,
        referenceStart: referenceStart,
      );
  void syncWallArcDraft() => bundle.wallDraftingHandler.syncWallArcDraft();
  RenderScenePoint draftLinePoint({
    int? excludeWallId,
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
    bool useOrthogonalSnap = true,
  }) =>
      bundle.surfaceEditingHandler.draftLinePoint(
        rawPoint: rawPoint,
        referenceStart: referenceStart,
        useOrthogonalSnap: useOrthogonalSnap,
        excludeWallId: excludeWallId,
      );
  RenderSceneObject? resolveHostWall(
    RenderScene scene,
    RenderSceneObject? preferredWall,
  ) =>
      bundle.surfaceEditingHandler.resolveHostWall(scene, preferredWall);
  void updateOpeningDraftPreview({
    required bool announce,
    required RenderSceneObject hostWall,
    required RenderScenePoint point,
    required RenderScene scene,
  }) =>
      bundle.wallEditingHandler.updateOpeningDraftPreview(
        scene: scene,
        hostWall: hostWall,
        point: point,
        announce: announce,
      );
  void updateRoomPlacementPreview(RenderSceneTapDetails details) =>
      bundle.roomHandler.updatePreview(details);
  RenderSceneObject? findWallNearPlanPoint(
    RenderScene scene,
    RenderScenePoint point, {
    double toleranceMeters = 0.45,
  }) =>
      WorkspacePlanPickResolver.findWallNearPlanPoint(
        scene,
        point,
        activeLevelId: sessionState.activeLevelId,
        toleranceMeters: toleranceMeters,
      );
  void syncOpeningDraft() => bundle.surfaceEditingHandler.syncOpeningDraft();
  RenderScenePoint surfaceBoundarySnap(RenderScenePoint rawPoint) =>
      bundle.surfaceEditingHandler.surfaceBoundarySnap(rawPoint);
  void syncSurfaceDraftPreview() =>
      bundle.surfaceEditingHandler.syncSurfaceDraftPreview();
  void beginSurfaceBoundarySegment(RenderScenePoint start) =>
      bundle.surfaceEditingHandler.beginSurfaceBoundarySegment(start);
  void updateSectionDraftPreview(
    RenderScenePoint start,
    RenderScenePoint end,
  ) =>
      bundle.sectionController.updateSectionDraftPreview(start, end);
  void handleSceneHover(RenderSceneTapDetails details) =>
      bundle.inputCoordinator.handleSceneHover(details);
  void updateMoveLevelPreview({
    required RenderScene scene,
    required RenderScenePoint point,
  }) =>
      bundle.wallEditingHandler.updateMoveLevelPreview(
        scene: scene,
        point: point,
      );
  void updateMoveWallPreview({
    required RenderScene scene,
    required RenderSceneObject wall,
    required RenderScenePoint point,
  }) =>
      bundle.wallEditingHandler.updateMoveWallPreview(
        scene: scene,
        wall: wall,
        point: point,
      );
  void updateMoveOpeningPreview({
    required RenderScene scene,
    required RenderSceneObject opening,
    required RenderScenePoint point,
  }) =>
      bundle.wallEditingHandler.updateMoveOpeningPreview(
        scene: scene,
        opening: opening,
        point: point,
      );
  void updateSurfaceBoundarySegment(
    RenderScenePoint? point, {
    bool announce = true,
  }) =>
      bundle.surfaceEditingHandler.updateSurfaceBoundarySegment(
        point,
        announce: announce,
      );
  void handleBoundaryEditDragStart(RenderScenePoint point) =>
      bundle.surfaceEditingHandler.handleBoundaryEditDragStart(point);
  void handleBoundaryEditDragUpdate(RenderScenePoint point) =>
      bundle.surfaceEditingHandler.handleBoundaryEditDragUpdate(point);
  void handleBoundaryEditDragEnd() =>
      bundle.surfaceEditingHandler.handleBoundaryEditDragEnd();
  Future<void> commitWallArc() => bundle.wallDraftingHandler.commitWallArc();
  Future<void> commitWallRectangle() =>
      bundle.wallDraftingHandler.commitWallRectangle();
  Future<void> commitWallDraft({required bool autoContinue}) =>
      bundle.wallDraftingHandler.commitWallDraft(autoContinue: autoContinue);
  Future<void> confirmDraft() => bundle.draftConfirmCoordinator.confirmDraft();
  Future<void> commitOpeningDraft(
    RenderScene scene,
    RenderSceneObject hostWall,
  ) =>
      bundle.surfaceEditingHandler.commitOpeningDraft(scene, hostWall);
  Future<void> commitSurfaceBoundarySegment(RenderScenePoint? point) =>
      bundle.surfaceEditingHandler.commitSurfaceBoundarySegment(point);
  Future<void> commitSectionDraft(
    RenderScenePoint start,
    RenderScenePoint end,
  ) =>
      bundle.sectionController.commitSectionDraft(
        start,
        end,
        context: isMounted() ? getContext() : null,
      );
  Future<void> commitStairDraft() => bundle.stairHandler.commitDraft();
  Future<void> commitRoomPlacement({RenderScenePoint? point}) =>
      bundle.roomHandler.commitPlacement(
        point: point,
        context: isMounted() ? getContext() : null,
      );
  Future<void> clearDraft() => bundle.authoringStateCoordinator.clearDraft();
  RenderScenePoint snapPoint(RenderScenePoint point) =>
      bundle.surfaceEditingHandler.snapPoint(point);
  Future<RenderSceneLoadResult> setWallAxisKeepingJoins({
    required RenderSceneObject wall,
    required RenderScenePoint start,
    required RenderScenePoint end,
  }) =>
      bundle.wallEditingHandler.setWallAxisKeepingJoins(
        wall: wall,
        start: start,
        end: end,
      );
  Future<void> applySceneChange(
    RenderScene scene, {
    required String message,
    bool authoritative = true,
    int? revealElementId,
    int? selectElementId,
  }) =>
      bundle.authoringStateCoordinator.applySceneChange(
        scene,
        message: message,
        authoritative: authoritative,
        revealElementId: revealElementId,
        selectElementId: selectElementId,
      );

  Future<String?> _showContextActionMenu(
    Offset globalPosition,
    RenderBox? overlay,
    List<PopupMenuEntry<String>> items,
  ) {
    return showMenu<String>(
      context: getContext(),
      position: RelativeRect.fromRect(
        Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1),
        Offset.zero & (overlay?.size ?? const Size(1, 1)),
      ),
      items: items,
    );
  }

  Future<void> _promptAndEditLevel(
    Offset globalPosition,
    RenderBox? overlay,
    RenderSceneLevel level,
  ) async {
    if (!isMounted()) return;
    final action = await _showContextActionMenu(
      globalPosition,
      overlay,
      const <PopupMenuEntry<String>>[
        PopupMenuItem<String>(value: 'edit_level', child: Text('Edit level')),
      ],
    );
    if (isMounted() && action == 'edit_level') {
      await showEditLevelDialog(level);
    }
  }

  Future<void> handleSceneSecondaryTap(RenderSceneTapDetails details) async {
    if (!isMounted()) return;

    final overlay =
        Overlay.of(getContext()).context.findRenderObject() as RenderBox?;

    final pickedLevel = details.pickedLevel;
    final tappedObject = details.pickedObject;
    if (pickedLevel != null && sessionState.projectionMode.isElevation) {
      await selectLevel(pickedLevel);
      await _promptAndEditLevel(details.globalPosition, overlay, pickedLevel);
      return;
    }
    if (tappedObject != null) {
      await selectObject(tappedObject);
    }
    if (tappedObject == null && sessionState.projectionMode.isElevation) {
      final scene = sessionState.scene;
      final level = scene == null
          ? null
          : pickLevelAtElevation(scene, details.modelPoint!);
      if (level != null) {
        await setActiveLevel(level.levelId);
        await _promptAndEditLevel(details.globalPosition, overlay, level);
        return;
      }
    }
    if (!isMounted()) return;

    final selected = tappedObject ?? selectedObject(sessionState.scene);
    if (selected == null || overlay == null) return;

    final action = await _showContextActionMenu(
      details.globalPosition,
      overlay,
      const <PopupMenuEntry<String>>[
        PopupMenuItem<String>(value: 'delete', child: Text('Delete')),
      ],
    );

    if (isMounted() && action == 'delete') {
      await deleteSelectedObject();
    }
  }

  void handleSceneMultiTouchStart() {
    if (draftSession.interactionMode == RenderSceneInteractionMode.addStair) {
      stairTool.reset();
      viewportController.setStairDraft(null);
      return;
    }
    if (draftSession.interactionMode == RenderSceneInteractionMode.addLevel) {
      runtime.levelTool.reset();
      viewportController.setWallDraft(null, null);
      return;
    }
    if (draftSession.interactionMode == RenderSceneInteractionMode.addSection) {
      draftSession.draftSectionStart = null;
      draftSession.draftSectionEnd = null;
      viewportController.setSectionDraft(null);
      return;
    }
    if (draftSession.interactionMode == RenderSceneInteractionMode.addCamera) {
      draftSession.draftCameraEye = null;
      draftSession.draftCameraTarget = null;
      viewportController.setCameraDraft(null);
      return;
    }
    if (!isSurfaceAuthoring()) {
      return;
    }

    draftSession.surfaceBoundaryMultiTouch = true;
    final lastPoint = surfaceTool.points.lastOrNull;
    notifyState(() {
      // Keep only committed corners. The live cursor belongs to the
      // one-finger authoring gesture and must not be committed by a pinch.
      surfaceTool.end = lastPoint;
      uiController.editStatusMessage = 'Two-finger pan/zoom: boundary drawing paused.';
    });
    syncSurfaceDraftPreview();
  }

  void handleSceneMultiTouchEnd() {
    if (!isSurfaceAuthoring()) {
      return;
    }

    draftSession.surfaceBoundaryMultiTouch = false;
    final count = surfaceTool.points.length;
    notifyState(() {
      uiController.editStatusMessage = count == 0
          ? 'Touch the first boundary corner, then drag the next segment.'
          : '$count boundary point(s) placed. Drag the next segment or close contour.';
    });
    syncSurfaceDraftPreview();
  }

  void handleSceneDragStart(RenderSceneTapDetails details) {
    final scene = sessionState.scene;
    if (scene == null) {
      return;
    }
    switch (draftSession.interactionMode) {
      case RenderSceneInteractionMode.select:
        final level = details.pickedLevel;
        if (level != null && details.modelPoint == null) {
          unawaited(selectLevel(level));
          handleMoveLevelStart(
            scene,
            details.modelPoint,
            pickedLevel: level,
          );
          return;
        }
        if ((details.pickedObject == null ||
                sessionState.projectionMode.isElevation) &&
            _beginDatumGuideDragIfHit(scene, details.modelPoint)) {
          return;
        }
        final wallCandidate = details.pickedObject?.kindKey == 'wall'
            ? details.pickedObject
            : (selectedObject(scene)?.kindKey == 'wall'
                ? selectedObject(scene)
                : null);
        if (wallCandidate != null && details.modelPoint != null) {
          final selStart = RenderSceneEditor.wallStartPoint(wallCandidate);
          final selEnd = RenderSceneEditor.wallEndPoint(wallCandidate);
          if (selStart != null && selEnd != null) {
            final p0 = viewportController.screenToModelPlan(
              Offset.zero,
              viewportController.viewportSize,
            );
            final p1 = viewportController.screenToModelPlan(
              const Offset(44.0, 0.0),
              viewportController.viewportSize,
            );
            final tol = (p0 != null && p1 != null) ? p0.distanceTo(p1) : 0.65;
            if (details.modelPoint!.distanceTo(selStart) <= tol ||
                details.modelPoint!.distanceTo(selEnd) <= tol ||
                details.pickedObject == wallCandidate) {
              unawaited(handleMoveWallTap(scene, wallCandidate, details.modelPoint));
              return;
            }
          }
        }
        if (details.pickedObject != null) {
          final object = details.pickedObject!;
          if (object.kindKey == 'wall') {
            unawaited(handleMoveWallTap(scene, object, details.modelPoint));
          } else if (object.kindKey == 'door' || object.kindKey == 'window') {
            unawaited(handleMoveOpeningTap(scene, object, details.modelPoint));
          } else if (object.kindKey == 'stair') {
            if (!_beginStairVertexDragIfHit(object, details.modelPoint)) {
              handleMoveElementStart(scene, object, details.modelPoint);
            }
          } else if (MepNetworkGeometry.isMepCurve(object) &&
              !MepNetworkGeometry.isContextReadOnly(object)) {
            handleMoveElementStart(scene, object, details.modelPoint);
          } else if (object.isFamilyInstance ||
              object.kindKey == 'column' ||
              object.kindKey == 'beam') {
            handleMoveElementStart(scene, object, details.modelPoint);
          } else {
            unawaited(selectObject(object));
          }
        }
        return;
      case RenderSceneInteractionMode.addBeam:
        final point = details.modelPoint;
        if (point == null) return;
        final snapped = _snapStructuralPoint(
          scene,
          point,
          referenceStart: wallTool.start,
        );
        if (!wallTool.hasStart) {
          wallTool.begin(snapped);
        } else {
          wallTool.preview(snapped);
        }
        viewportController.setWallDraft(wallTool.start, wallTool.end);
        notifyState(() {
          uiController.editStatusMessage = wallTool.hasSegment
              ? 'Balkani yakunlash uchun barmoqni qo‘yib yuboring.'
              : 'Ikkinchi ustun/nuqtaga torting yoki bosing.';
        });
        return;
      case RenderSceneInteractionMode.addWall:
        final point = details.modelPoint;
        if (point == null) return;
        if (wallTool.drawMode == WallDrawMode.arc) {
          final snapped = wallDraftPoint(
            rawPoint: point,
            referenceStart: wallTool.arcEnd ?? wallTool.arcStart,
          );
          final hadFirstPoint = wallTool.hasArcFirstPoint;
          final hadSecondPoint = wallTool.hasArcSecondPoint;
          if (!hadFirstPoint) {
            wallTool.beginArcFirstAdjustment(snapped);
          } else if (!hadSecondPoint) {
            wallTool.beginArcSecondAdjustment(snapped);
          } else {
            wallTool.beginArcControlAdjustment(snapped);
          }
          syncWallArcDraft();
          notifyState(() {
            uiController.editStatusMessage = !hadFirstPoint
                ? 'Drag to set the first point.'
                : !hadSecondPoint
                    ? 'Drag to set the second point. Release to lock it; the midpoint handle is ready next.'
                    : 'Drag the midpoint handle to set the radius, then release.';
          });
          return;
        }
        final snapped = wallDraftPoint(
          rawPoint: point,
          referenceStart: wallTool.start,
        );
        if (!wallTool.hasStart) {
          wallTool.begin(snapped);
        } else {
          wallTool.preview(snapped);
        }
        viewportController.setWallDraft(wallTool.start, wallTool.end);
        notifyState(() {
          uiController.editStatusMessage = wallTool.hasSegment
              ? wallTool.drawMode == WallDrawMode.rectangle
                  ? 'Release to create the four walls of this rectangle.'
                  : 'Release to create this wall.'
              : wallTool.drawMode == WallDrawMode.rectangle
                  ? 'Drag to the opposite corner, or tap it.'
                  : 'Drag to draw, or tap the next wall corner.';
        });
        return;
      case RenderSceneInteractionMode.addDoor:
      case RenderSceneInteractionMode.addWindow:
        final point = details.modelPoint;
        final hostWall = details.pickedObject?.kindKey == 'wall'
            ? details.pickedObject
            : (point == null ? null : findWallNearPlanPoint(scene, point));
        if (hostWall == null || point == null) {
          notifyState(() {
            uiController.editStatusMessage = 'Long-press a wall to place an opening.';
            openingTool.setHostWall(null);
            draftSession.openingGestureActive = false;
          });
          return;
        }
        // Lock the host before any move sample is processed.  A touch can
        // briefly hit another wall at a dense corner or through a wall cut,
        // but moving a door/window must remain an offset along the wall that
        // received the initial contact.
        notifyState(() {
          draftSession.openingGestureActive = true;
        });
        updateOpeningDraftPreview(
          scene: scene,
          hostWall: hostWall,
          point: point,
          announce: true,
        );
        return;
      case RenderSceneInteractionMode.addWallOpening:
        final point = details.modelPoint;
        final hostWall = details.pickedObject?.kindKey == 'wall'
            ? details.pickedObject
            : (point == null
                ? openingTool.hostWall
                : findWallNearPlanPoint(scene, point) ?? openingTool.hostWall);
        if (hostWall == null || point == null) {
          notifyState(() {
            uiController.editStatusMessage = 'Devorda o‘yiq chizish uchun devorni tanlang.';
          });
          return;
        }
        openingTool.setHostWall(hostWall);
        draftSession.openingGestureActive = true;
        final rawOffset = RenderSceneEditor.wallOffsetMeters(hostWall, point);
        if (rawOffset != null && rawOffset.isFinite) {
          draftSession.wallOpeningDragStartOffset = rawOffset;
          openingTool.setOffset(rawOffset);
          syncOpeningDraft();
        }
        return;
      case RenderSceneInteractionMode.addRoom:
        updateRoomPlacementPreview(details);
        return;
      case RenderSceneInteractionMode.addFloor:
      case RenderSceneInteractionMode.addSlab:
      case RenderSceneInteractionMode.addCeiling:
      case RenderSceneInteractionMode.addRoof:
        draftSession.surfaceBoundaryMultiTouch = false;
        final point = details.modelPoint;
        if (point == null) return;
        if (surfaceTool.drawMode == RenderSceneSurfaceDrawMode.polyline) {
          if (draftSession.editingSurfaceTarget != null) {
            handleBoundaryEditDragStart(point);
            return;
          }
          final points = surfaceTool.points;
          if (points.isNotEmpty) {
            int? bestVertexIndex;
            double bestVertexDist = 0.65;
            final maxCheckIndex = surfaceTool.boundaryClosed
                ? points.length
                : points.length - 1;
            for (var i = 0; i < maxCheckIndex; i++) {
              final dist = PlanSketchGeometry.planDistance(points[i], point);
              if (dist < bestVertexDist) {
                bestVertexDist = dist;
                bestVertexIndex = i;
              }
            }
            if (bestVertexIndex != null) {
              draftSession.draggingSurfaceVertexIndex = bestVertexIndex;
              notifyState(() {
                uiController.editStatusMessage =
                    '${bestVertexIndex! + 1}-burchak nuqtasi tanlandi. Siljitish uchun torting.';
              });
              return;
            }
          }
          beginSurfaceBoundarySegment(point);
          return;
        }
        if (surfaceTool.drawMode != RenderSceneSurfaceDrawMode.rectangle) return;
        final snapped = getSnapDraftToGrid() ? snapPoint(point) : point;
        notifyState(() {
          if (surfaceTool.start == null) {
            surfaceTool.start = snapped;
            surfaceTool.end = snapped;
            surfaceTool.points
              ..clear()
              ..add(snapped);
          } else {
            surfaceTool.end = snapped;
            if (surfaceTool.points.length == 1) {
              surfaceTool.points.add(snapped);
            } else {
              surfaceTool.points[1] = snapped;
            }
          }
          uiController.editStatusMessage = 'Drag and release to create rectangle.';
        });
        syncSurfaceDraftPreview();
        return;
      case RenderSceneInteractionMode.addStair:
        final point = details.modelPoint;
        if (point == null) return;
        final ref = stairTool.pathPoints.lastOrNull ?? stairTool.start;
        final rawSnapped = draftLinePoint(
          rawPoint: point,
          referenceStart: ref,
        );
        final snapped = ref == null
            ? rawSnapped
            : bundle.stairHandler.clampStairPointToLevelRun(ref, rawSnapped);
        if (!stairTool.hasStart) {
          stairTool.begin(snapped);
        } else {
          stairTool.preview(snapped);
        }
        bundle.stairHandler.syncStairDraftPreview();
        return;
      case RenderSceneInteractionMode.addSection:
        final point = details.modelPoint;
        if (point == null) return;
        final snapped = draftLinePoint(
          rawPoint: point,
          referenceStart: draftSession.draftSectionStart,
          useOrthogonalSnap: true,
        );
        if (draftSession.draftSectionStart == null) {
          notifyState(() {
            draftSession.draftSectionStart = snapped;
            draftSession.draftSectionEnd = snapped;
            uiController.editStatusMessage =
                'Boshlang‘ich nuqta qo‘yildi. Qirqim oxirgi nuqtasini bosing yoki torting.';
            uiController.statusMessage = uiController.editStatusMessage;
          });
          updateSectionDraftPreview(snapped, snapped);
        } else {
          updateSectionDraftPreview(draftSession.draftSectionStart!, snapped);
        }
        return;
      case RenderSceneInteractionMode.addCamera:
        final point = details.modelPoint;
        if (point == null) return;
        final snapped = draftLinePoint(
          rawPoint: point,
          referenceStart: draftSession.draftCameraEye,
          useOrthogonalSnap: false,
        );
        if (draftSession.draftCameraEye == null) {
          notifyState(() {
            draftSession.draftCameraEye = snapped;
            draftSession.draftCameraTarget = snapped;
          });
          bundle.projectViewsCoordinator
              .updateCameraDraftPreview(snapped, snapped);
        } else {
          bundle.projectViewsCoordinator
              .updateCameraDraftPreview(draftSession.draftCameraEye!, snapped);
        }
        return;
      case RenderSceneInteractionMode.moveWall:
        handleMoveWallTap(scene, details.pickedObject, details.modelPoint);
        return;
      case RenderSceneInteractionMode.addLevel:
        final point = details.modelPoint;
        if (point == null) return;
        if (!sessionState.projectionMode.isElevation) {
          unawaited(bundle.moveStartHandlers.handleAddLevelTap(point));
          return;
        }
        final snapped = bundle.moveStartHandlers.levelDraftPoint(
          rawPoint: point,
          referenceStart: runtime.levelTool.start,
        );
        if (runtime.levelTool.start == null) {
          runtime.levelTool.begin(snapped);
          viewportController.setWallDraft(snapped, snapped);
          notifyState(() {
            uiController.editStatusMessage =
                'Level balandligi: ${sessionState.units.formatLength(snapped.z)}. Tortib uzunligini belgilang.';
          });
        } else {
          final alignedStart = RenderScenePoint(
            x: runtime.levelTool.start!.x,
            y: runtime.levelTool.start!.y,
            z: snapped.z,
          );
          runtime.levelTool.begin(alignedStart);
          runtime.levelTool.preview(snapped);
          viewportController.setWallDraft(alignedStart, snapped);
        }
        return;
      case RenderSceneInteractionMode.moveLevel:
        handleMoveLevelStart(
          scene,
          details.modelPoint,
          pickedLevel: details.pickedLevel,
        );
        return;
      case RenderSceneInteractionMode.moveOpening:
        handleMoveOpeningTap(scene, details.pickedObject, details.modelPoint);
        return;
      default:
        return;
    }
  }

  void handleSceneDragUpdate(RenderSceneTapDetails details) {
    final scene = sessionState.scene;
    final point = details.modelPoint;
    if (scene == null || point == null) {
      return;
    }
    if (details.pointerCount > 1) {
      return;
    }
    switch (draftSession.interactionMode) {
      case RenderSceneInteractionMode.select:
        if (draftSession.draftDatumGuide != null) {
          _updateDatumGuideDrag(point);
        } else if (draftSession.draftStairEditTarget != null) {
          _updateStairVertexDrag(point);
        } else if (draftSession.draftMoveLevelId != null) {
          updateMoveLevelPreview(scene: scene, point: point);
        } else {
          final target = draftSession.draftMoveTarget;
          if (target?.kindKey == 'wall') {
            updateMoveWallPreview(scene: scene, wall: target!, point: point);
          } else if (target?.kindKey == 'door' || target?.kindKey == 'window') {
            updateMoveOpeningPreview(
                scene: scene, opening: target!, point: point);
          } else if (target != null && MepNetworkGeometry.isMepCurve(target)) {
            final anchor = draftSession.moveAnchorPoint;
            if (anchor != null) {
              final delta = point - anchor;
              draftSession.draftMoveElementPoint = point;
              viewportController.setObjectMoveDraft(
                RenderSceneObjectMoveDraft(
                  object: target,
                  delta: delta,
                ),
              );
              final plan = MepNetworkGeometry.computeMepMovePlan(
                scene: scene,
                target: target,
                delta: delta,
              );
              uiController.editStatusMessage =
                  '${prettySceneKind(target.kind)} siljitish: '
                  '${plan.translatedFittingIds.length} ta tirsak, '
                  '${plan.stretchedNeighborCount} ta ulangan segment.';
            } else {
              draftSession.draftMoveElementPoint = point;
            }
          } else if (target?.isFamilyInstance == true ||
              target?.kindKey == 'stair') {
            final anchor = draftSession.moveAnchorPoint;
            if (anchor != null) {
              final snapResult = FamilyWallSnapping.snapPoint(
                scene: scene,
                target: target!,
                rawPoint: point,
                anchorPoint: anchor,
                activeLevelId: sessionState.activeLevelId,
              );
              draftSession.draftMoveElementPoint = snapResult.snappedPoint;
              viewportController.setObjectMoveDraft(
                RenderSceneObjectMoveDraft(
                  object: target,
                  delta: snapResult.snappedDelta,
                ),
              );
              if (snapResult.isSnappedToWall) {
                uiController.editStatusMessage =
                    '${prettySceneKind(target.kind)} devorga snap bo\'ldi.';
              } else {
                uiController.editStatusMessage =
                    '${prettySceneKind(target.kind)} ni kerakli joyga siljiting.';
              }
            } else {
              draftSession.draftMoveElementPoint = point;
            }
          }
        }
        return;
      case RenderSceneInteractionMode.moveWall:
        final target = draftSession.draftMoveTarget ?? selectedObject(scene);
        if (target != null && target.kindKey == 'wall') {
          updateMoveWallPreview(scene: scene, wall: target, point: point);
        }
        return;
      case RenderSceneInteractionMode.addLevel:
        final levelStart = runtime.levelTool.start;
        if (levelStart != null) {
          final snapped = bundle.moveStartHandlers.levelDraftPoint(
            rawPoint: point,
            referenceStart: levelStart,
          );
          final alignedStart = RenderScenePoint(
            x: levelStart.x,
            y: levelStart.y,
            z: snapped.z,
          );
          runtime.levelTool.begin(alignedStart);
          runtime.levelTool.preview(snapped);
          viewportController.setWallDraft(alignedStart, snapped);
          notifyState(() {
            uiController.editStatusMessage =
                'Level balandligi: ${sessionState.units.formatLength(snapped.z)}';
          });
        }
        return;
      case RenderSceneInteractionMode.moveLevel:
        updateMoveLevelPreview(scene: scene, point: point);
        return;
      case RenderSceneInteractionMode.moveOpening:
        final target = draftSession.draftMoveTarget ?? selectedObject(scene);
        if (target != null &&
            (target.kindKey == 'door' || target.kindKey == 'window')) {
          updateMoveOpeningPreview(
              scene: scene, opening: target, point: point);
        }
        return;
      case RenderSceneInteractionMode.addDoor:
      case RenderSceneInteractionMode.addWindow:
        handleSceneHover(details);
        return;
      case RenderSceneInteractionMode.addWallOpening:
        final hostWall = openingTool.hostWall;
        if (hostWall != null) {
          final currentOffset = RenderSceneEditor.wallOffsetMeters(hostWall, point);
          if (currentOffset != null && currentOffset.isFinite) {
            final startOffset = draftSession.wallOpeningDragStartOffset;
            if (startOffset != null) {
              final minOff = math.min(startOffset, currentOffset);
              final maxOff = math.max(startOffset, currentOffset);
              final span = maxOff - minOff;
              if (span >= 0.15) {
                openingTool.setWidth(WallAuthoringGeometry.snapDouble(
                  span,
                  enabled: getSnapDraftToGrid(),
                  step: 0.1,
                ));
                openingTool.setOffset(WallAuthoringGeometry.snapDouble(
                  (minOff + maxOff) * 0.5,
                  enabled: getSnapDraftToGrid(),
                  step: 0.05,
                ));
              } else {
                openingTool.setOffset(WallAuthoringGeometry.snapDouble(
                  currentOffset,
                  enabled: getSnapDraftToGrid(),
                  step: 0.1,
                ));
              }
            } else {
              openingTool.setOffset(WallAuthoringGeometry.snapDouble(
                currentOffset,
                enabled: getSnapDraftToGrid(),
                step: 0.1,
              ));
            }
            syncOpeningDraft();
            notifyState(() {
              uiController.editStatusMessage =
                  'O‘yiq: ${sessionState.units.formatLength(openingTool.widthMeters)} × ${sessionState.units.formatLength(openingTool.heightMeters)}. Finish tugmasini bosing.';
            });
          }
        }
        return;
      case RenderSceneInteractionMode.addRoom:
        updateRoomPlacementPreview(details);
        return;
      case RenderSceneInteractionMode.addBeam:
        handleAddBeamHover(details);
        return;
      case RenderSceneInteractionMode.addWall:
      case RenderSceneInteractionMode.addFloor:
      case RenderSceneInteractionMode.addSlab:
      case RenderSceneInteractionMode.addCeiling:
      case RenderSceneInteractionMode.addRoof:
      case RenderSceneInteractionMode.addStair:
        if ((draftSession.interactionMode == RenderSceneInteractionMode.addFloor ||
                draftSession.interactionMode ==
                    RenderSceneInteractionMode.addSlab ||
                draftSession.interactionMode == RenderSceneInteractionMode.addCeiling ||
                draftSession.interactionMode == RenderSceneInteractionMode.addRoof) &&
            surfaceTool.drawMode == RenderSceneSurfaceDrawMode.polyline) {
          if (draftSession.editingSurfaceTarget != null ||
              draftSession.draggingSurfaceVertexIndex != null) {
            handleBoundaryEditDragUpdate(point);
            return;
          }
          updateSurfaceBoundarySegment(point, announce: false);
          return;
        }
        handleSceneHover(details);
        return;
      case RenderSceneInteractionMode.addSection:
        final start = draftSession.draftSectionStart;
        if (start != null) {
          final snapped = draftLinePoint(
            rawPoint: point,
            referenceStart: start,
            useOrthogonalSnap: true,
          );
          updateSectionDraftPreview(start, snapped);
        }
        return;
      case RenderSceneInteractionMode.addCamera:
        final eye = draftSession.draftCameraEye;
        if (eye != null) {
          bundle.projectViewsCoordinator.updateCameraDraftPreview(eye, point);
        }
        return;
      default:
        return;
    }
  }

  Future<void> handleSceneDragEnd(RenderSceneTapDetails details) async {
    switch (draftSession.interactionMode) {
      case RenderSceneInteractionMode.addBeam:
        handleAddBeamHover(details);
        if (wallTool.hasSegment) {
          await commitBeamDraft();
        }
        return;
      case RenderSceneInteractionMode.addWall:
        if (wallTool.drawMode == WallDrawMode.arc) {
          // First and second endpoint gestures are provisional until release.
          // The third gesture is the only one that commits a curved wall.
          if (wallTool.isArcFirstPointAdjustmentActive) {
            wallTool.commitArcFirst();
            syncWallArcDraft();
          } else if (wallTool.isArcSecondPointAdjustmentActive) {
            wallTool.commitArcSecond();
            syncWallArcDraft();
          } else if (wallTool.hasSegment &&
              wallTool.isArcControlAdjustmentActive) {
            await commitWallArc();
          }
          return;
        }
        handleSceneHover(details);
        if (wallTool.hasSegment) {
          if (wallTool.drawMode == WallDrawMode.rectangle) {
            await commitWallRectangle();
          } else {
            await commitWallDraft(autoContinue: true);
          }
        }
        return;
      case RenderSceneInteractionMode.addDoor:
      case RenderSceneInteractionMode.addWindow:
        final scene = sessionState.scene;
        final hostWall = openingTool.hostWall;
        final draft = viewportController.draftOpening;
        // The draft already contains the last previewed wall-local offset.
        // Do not re-pick/re-project at PointerUp: Android may deliver a
        // delayed release sample, and a fresh hit can select a neighbouring
        // wall.  Recomputing here was the source of the visible left/right
        // jump between the finger preview and the committed opening.
        draftSession.openingGestureActive = false;
        if (scene == null || hostWall == null || draft == null) return;
        if (draft.valid) {
          await commitOpeningDraft(scene, hostWall);
        } else if (isMounted()) {
          notifyState(() {
            uiController.editStatusMessage = draft.message;
          });
        }
        return;
      case RenderSceneInteractionMode.addWallOpening:
        draftSession.openingGestureActive = false;
        draftSession.wallOpeningDragStartOffset = null;
        if (isMounted()) {
          notifyState(() {
            uiController.editStatusMessage =
                'O‘yiq uzunligi: ${sessionState.units.formatLength(openingTool.widthMeters)}. Balandlikni sozlang va Yakunlash (Finish) tugmasini bosing.';
          });
        }
        return;
      case RenderSceneInteractionMode.addRoom:
        updateRoomPlacementPreview(details);
        await commitRoomPlacement(point: details.modelPoint);
        return;
      case RenderSceneInteractionMode.addFloor:
      case RenderSceneInteractionMode.addSlab:
      case RenderSceneInteractionMode.addCeiling:
      case RenderSceneInteractionMode.addRoof:
        if (draftSession.surfaceBoundaryMultiTouch || details.pointerCount > 1) {
          return;
        }
        if (surfaceTool.drawMode == RenderSceneSurfaceDrawMode.polyline) {
          if (draftSession.editingSurfaceTarget != null ||
              draftSession.draggingSurfaceVertexIndex != null) {
            handleBoundaryEditDragEnd();
            return;
          }
          await commitSurfaceBoundarySegment(details.modelPoint);
          return;
        }
        if (surfaceTool.drawMode != RenderSceneSurfaceDrawMode.rectangle) return;
        handleSceneHover(details);
        if (SurfaceAuthoringGeometry.isUsableRectangle(
          surfaceTool.start,
          surfaceTool.end,
        )) {
          await confirmDraft();
        }
        return;
      case RenderSceneInteractionMode.addStair:
        final point = details.modelPoint;
        if (point != null && stairTool.hasStart) {
          final ref = stairTool.pathPoints.lastOrNull ?? stairTool.start;
          final rawSnapped =
              draftLinePoint(rawPoint: point, referenceStart: ref);
          final snapped = ref == null
              ? rawSnapped
              : bundle.stairHandler.clampStairPointToLevelRun(ref, rawSnapped);
          stairTool.addPoint(snapped);
          bundle.stairHandler.syncStairDraftPreview();
        }
        if (stairTool.hasCompleteLayout) {
          await commitStairDraft();
        } else if (isMounted()) {
          notifyState(() {
            uiController.editStatusMessage = stairTool.layoutKind == 3
                ? '${stairTool.pathPoints.length} nuqta qo\'shildi. Davom eting yoki Finish (✓) bosing.'
                : 'Yana ${stairTool.requiredPointCount - stairTool.pathPoints.length} ta nuqta qo\'ying.';
          });
        }
        return;
      case RenderSceneInteractionMode.addSection:
        final point = details.modelPoint;
        if (point != null && draftSession.draftSectionStart != null) {
          final snapped = draftLinePoint(
            rawPoint: point,
            referenceStart: draftSession.draftSectionStart,
            useOrthogonalSnap: true,
          );
          draftSession.draftSectionEnd = snapped;
        }
        final start = draftSession.draftSectionStart;
        final end = draftSession.draftSectionEnd;
        if (start != null && end != null && start.distanceTo(end) >= 0.3) {
          await commitSectionDraft(start, end);
        }
        return;
      case RenderSceneInteractionMode.addCamera:
        final point = details.modelPoint;
        if (point != null && draftSession.draftCameraEye != null) {
          draftSession.draftCameraTarget = point;
        }
        final eye = draftSession.draftCameraEye;
        final target = draftSession.draftCameraTarget;
        if (eye != null && target != null && eye.distanceTo(target) >= 0.3) {
          await bundle.projectViewsCoordinator.commitCameraDraft(eye, target);
        }
        return;
      case RenderSceneInteractionMode.select:
        await _commitSelectModeDragEnd();
        return;
      case RenderSceneInteractionMode.addLevel:
        final levelStart = runtime.levelTool.start;
        final levelEnd = runtime.levelTool.end;
        if (levelStart != null &&
            levelEnd != null &&
            levelStart.distanceTo(levelEnd) >= 0.25) {
          await bundle.moveStartHandlers.commitLevelDraft();
        }
        return;
      case RenderSceneInteractionMode.moveWall:
      case RenderSceneInteractionMode.moveOpening:
      case RenderSceneInteractionMode.moveLevel:
        if (draftCanConfirm()) {
          await confirmDraft();
        }
        return;
      default:
        return;
    }
  }

  Future<void> _commitSelectModeDragEnd() => WorkspaceSelectDragCommit.commit(
        runtime: runtime,
        bundle: bundle,
      );

  DatumHorizontalAxis get _elevationHorizontalAxis =>
      sessionState.projectionMode.planarDescriptor?.horizontalAxis ==
              RenderSceneAxis.y
          ? DatumHorizontalAxis.y
          : DatumHorizontalAxis.x;

  bool _beginDatumGuideDragIfHit(
    RenderScene scene,
    RenderScenePoint? modelPoint,
  ) {
    if (modelPoint == null) return false;
    final isPlan = sessionState.projectionMode == RenderSceneProjectionMode.topDown;
    final isElevation = sessionState.projectionMode.isElevation;
    if (!isPlan && !isElevation) return false;
    final guides = DatumGuideEditor.guidesForScene(
      scene,
      isPlan: isPlan,
      isElevation: isElevation,
      elevationHorizontalAxis: _elevationHorizontalAxis,
    );
    final hit = DatumGuideEditor.pickDatumGuide(
      guides: guides,
      point: modelPoint,
      isElevation: isElevation,
      elevationHorizontalAxis: _elevationHorizontalAxis,
      prioritizedGuideId: viewportController.selectedDatumGuideId,
    );
    if (hit == null) return false;
    viewportController.setSelectedDatumGuideId(hit.guide.id);
    if (hit.guide.kind == DatumGuideKind.level && hit.guide.level != null) {
      unawaited(selectLevel(hit.guide.level!));
    }
    notifyState(() {
      draftSession.draftDatumGuide = hit.guide;
      draftSession.draftDatumHandle = hit.handle;
      draftSession.moveAnchorPoint = modelPoint;
      draftSession.draftDatumStart = hit.guide.start;
      draftSession.draftDatumEnd = hit.guide.end;
      if (hit.guide.kind == DatumGuideKind.level &&
          hit.handle == DatumGuideHandle.body &&
          hit.guide.level != null) {
        draftSession.draftMoveLevelId = hit.guide.level!.levelId;
        draftSession.moveLevelOriginalElevation =
            hit.guide.level!.elevationMeters;
      }
      uiController.editStatusMessage = hit.handle == DatumGuideHandle.body
          ? '${hit.guide.label} siljitilmoqda.'
          : '${hit.guide.label} uzunligi o\'zgartirilmoqda.';
    });
    viewportController.setDatumDraft(hit.guide.start, hit.guide.end);
    return true;
  }

  void _updateDatumGuideDrag(RenderScenePoint point) {
    final guide = draftSession.draftDatumGuide;
    final handle = draftSession.draftDatumHandle;
    final anchor = draftSession.moveAnchorPoint;
    if (guide == null || handle == null || anchor == null) return;
    final (nextStart, nextEnd) = DatumGuideEditor.computeUpdatedEndpoints(
      guide: guide,
      handle: handle,
      anchor: anchor,
      current: point,
      elevationHorizontalAxis: _elevationHorizontalAxis,
    );
    draftSession.draftDatumStart = nextStart;
    draftSession.draftDatumEnd = nextEnd;
    viewportController.setDatumDraft(nextStart, nextEnd);
    if (guide.kind == DatumGuideKind.level && handle == DatumGuideHandle.body) {
      uiController.editStatusMessage =
          '${guide.label}: ${sessionState.units.formatLength(nextEnd.z)}';
    }
  }

  bool _beginStairVertexDragIfHit(
    RenderSceneObject stair,
    RenderScenePoint? modelPoint,
  ) {
    if (modelPoint == null) return false;
    final params = StairElementParameters.fromObject(stair);
    if (params.pathPoints.length < 2) return false;
    final pts = List<RenderScenePoint>.from(params.pathPoints);
    final p0 = viewportController.screenToModelPlan(
      Offset.zero,
      viewportController.viewportSize,
    );
    final p1 = viewportController.screenToModelPlan(
      const Offset(42.0, 0.0),
      viewportController.viewportSize,
    );
    final tol =
        math.max(0.55, (p0 != null && p1 != null) ? p0.distanceTo(p1) : 0.65);

    int? vertexIndex;
    var bestDist = tol;
    for (var i = 0; i < pts.length; i++) {
      final d = PlanSketchGeometry.planDistance(pts[i], modelPoint);
      if (d < bestDist) {
        bestDist = d;
        vertexIndex = i;
      }
    }
    if (vertexIndex == null) {
      for (var i = 1; i < pts.length; i++) {
        final mid = RenderScenePoint(
          x: (pts[i - 1].x + pts[i].x) * 0.5,
          y: (pts[i - 1].y + pts[i].y) * 0.5,
          z: pts[i].z,
        );
        final d = PlanSketchGeometry.planDistance(mid, modelPoint);
        if (d < bestDist) {
          bestDist = d;
          vertexIndex = i;
          pts.insert(i, mid);
          break;
        }
      }
    }
    if (vertexIndex == null) return false;

    notifyState(() {
      draftSession.draftStairEditTarget = stair;
      draftSession.draftStairVertexIndex = vertexIndex;
      draftSession.draftStairPathPoints = pts;
      uiController.editStatusMessage =
          "Zina nuqtasi tanlandi. Shaklini o'zgartirish uchun torting.";
    });
    viewportController.setStairDraft(
      RenderSceneStairDraft(
        pathPoints: pts,
        widthMeters: params.widthMeters ?? 1.2,
        landingDepthMeters: params.landingDepthMeters,
        layoutKind: pts.length == 2 ? 0 : 3,
        treadCount: params.treadCount ?? 14,
        label: 'Tahrirlash (${pts.length} nuqta)',
      ),
    );
    return true;
  }

  void _updateStairVertexDrag(RenderScenePoint point) {
    final stair = draftSession.draftStairEditTarget;
    final idx = draftSession.draftStairVertexIndex;
    final pts = draftSession.draftStairPathPoints;
    if (stair == null ||
        idx == null ||
        pts == null ||
        idx < 0 ||
        idx >= pts.length) {
      return;
    }
    final neighbor =
        idx > 0 ? pts[idx - 1] : (pts.length > 1 ? pts[1] : null);
    final snapped = draftLinePoint(rawPoint: point, referenceStart: neighbor);
    pts[idx] = snapped;
    final params = StairElementParameters.fromObject(stair);
    viewportController.setStairDraft(
      RenderSceneStairDraft(
        pathPoints: List<RenderScenePoint>.from(pts),
        widthMeters: params.widthMeters ?? 1.2,
        landingDepthMeters: params.landingDepthMeters,
        layoutKind: pts.length == 2 ? 0 : 3,
        treadCount: params.treadCount ?? 14,
        label: 'Tahrirlash (${pts.length} nuqta)',
      ),
    );
  }

  RenderScenePoint _snapStructuralPoint(
    RenderScene scene,
    RenderScenePoint raw, {
    RenderScenePoint? referenceStart,
  }) {
    final activeLevelId = sessionState.activeLevelId;
    RenderScenePoint? bestColumnCenter;
    var bestDist = 0.45;
    for (final object in scene.objects) {
      if (object.kindKey != 'column') continue;
      if (activeLevelId != null &&
          object.levelId != null &&
          object.levelId != activeLevelId) {
        continue;
      }
      final cx =
          elementParameterDouble(object, 'position_x') ?? object.bounds.center.x;
      final cy =
          elementParameterDouble(object, 'position_y') ?? object.bounds.center.y;
      final dx = raw.x - cx;
      final dy = raw.y - cy;
      final d = math.sqrt(dx * dx + dy * dy);
      if (d <= bestDist) {
        bestDist = d;
        bestColumnCenter = RenderScenePoint(x: cx, y: cy, z: raw.z);
      }
    }
    if (bestColumnCenter != null) {
      return bestColumnCenter;
    }
    return wallDraftPoint(
      rawPoint: raw,
      referenceStart: referenceStart,
    );
  }

  Future<void> handleAddColumnTap(RenderScenePoint? modelPoint) async {
    final scene = sessionState.scene;
    if (scene == null || modelPoint == null) return;
    final levelId =
        sessionState.activeLevelId ?? scene.levels.firstOrNull?.levelId;
    if (levelId == null) return;
    final snapped = _snapStructuralPoint(scene, modelPoint);
    final height = scene.levelById(levelId)?.defaultWallHeightMeters ?? 3.20;
    await mutationCoordinator.execute(
      scene: scene,
      message: 'Ustun (${StructuralPresets.defaultColumnWidthMeters}×${StructuralPresets.defaultColumnDepthMeters} m) qo‘shildi.',
      engineAction: (commands) => commands.createColumn(
        levelId: levelId,
        position: snapped,
        widthMeters: StructuralPresets.defaultColumnWidthMeters,
        depthMeters: StructuralPresets.defaultColumnDepthMeters,
        heightMeters: height,
      ),
    );
  }

  void handleAddBeamHover(RenderSceneTapDetails details) {
    final scene = sessionState.scene;
    final point = details.modelPoint;
    if (scene == null || point == null || !wallTool.hasStart) return;
    final snapped = _snapStructuralPoint(
      scene,
      point,
      referenceStart: wallTool.start,
    );
    wallTool.preview(snapped);
    viewportController.setWallDraft(wallTool.start, wallTool.end);
  }

  Future<void> handleAddBeamTap(RenderScenePoint? modelPoint) async {
    final scene = sessionState.scene;
    if (scene == null || modelPoint == null) return;
    final snapped = _snapStructuralPoint(
      scene,
      modelPoint,
      referenceStart: wallTool.start,
    );
    if (!wallTool.hasStart) {
      wallTool.begin(snapped);
      viewportController.setWallDraft(wallTool.start, wallTool.end);
      notifyState(() {
        uiController.editStatusMessage =
            'Balka boshlang‘ich nuqtasi qo‘yildi. Ikkinchi ustun yoki nuqtani bosing.';
      });
      return;
    }
    wallTool.preview(snapped);
    if (wallTool.hasSegment) {
      await commitBeamDraft();
    }
  }

  Future<void> commitBeamDraft() async {
    final scene = sessionState.scene;
    final start = wallTool.start;
    final end = wallTool.end;
    if (scene == null || start == null || end == null) return;
    if (PlanSketchGeometry.planDistance(start, end) < 0.25) {
      wallTool.clearDraft();
      viewportController.setWallDraft(null, null);
      return;
    }
    final levelId =
        sessionState.activeLevelId ?? scene.levels.firstOrNull?.levelId;
    if (levelId == null) return;
    final levelHeight =
        scene.levelById(levelId)?.defaultWallHeightMeters ?? 3.20;
    wallTool.clearDraft();
    viewportController.setWallDraft(null, null);
    await mutationCoordinator.execute(
      scene: scene,
      message: 'Balka qo‘shildi va ustun/balka kesimlari avtomatik bog‘landi.',
      engineAction: (commands) => commands.createBeam(
        levelId: levelId,
        start: start,
        end: end,
        widthMeters: StructuralPresets.defaultBeamWidthMeters,
        heightMeters: StructuralPresets.defaultBeamHeightMeters,
        elevationOffsetMeters: levelHeight,
        verticalJustification: BeamVerticalJustificationOption.top.value,
      ),
    );
  }
}
