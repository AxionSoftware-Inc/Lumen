import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../authoring/application/geometry/family_wall_snapping.dart';
import '../../../authoring/application/geometry/plan_sketch_geometry.dart';
import '../../../authoring/application/geometry/surface_authoring_geometry.dart';
import '../../../authoring/application/geometry/wall_authoring_geometry.dart';
import '../../../authoring/application/scene/render_scene_editor.dart';
import '../../../authoring/application/unified_scene_mutation_coordinator.dart';
import '../../../authoring/presentation/tools/opening_tool_controller.dart';
import '../../../authoring/presentation/tools/stair_tool_controller.dart';
import '../../../authoring/presentation/tools/surface_tool_controller.dart';
import '../../../authoring/presentation/tools/wall_tool_controller.dart';
import '../../../authoring/presentation/viewer_draft_session_controller.dart';
import '../../domain/view/view_configuration.dart';
import '../viewport/render_scene_viewport_controller.dart';
import '../viewport/render_scene_viewport_planar.dart';
import '../viewport/render_scene_viewport_types.dart';
import 'viewer_workspace_ui_controller.dart';

/// Coordinates scene secondary-tap context menus, multi-touch surface guard,
/// and pointer drag gestures across authoring and selection modes.
class WorkspaceSceneInteractionCoordinator {
  const WorkspaceSceneInteractionCoordinator({
    required this.uiController,
    required this.draftSession,
    required this.wallTool,
    required this.openingTool,
    required this.stairTool,
    required this.surfaceTool,
    required this.viewportController,
    required this.mutationCoordinator,
    required this.getContext,
    required this.isMounted,
    required this.getScene,
    required this.getActiveLevelId,
    required this.getProjectionMode,
    required this.getSnapDraftToGrid,
    required this.isSurfaceAuthoring,
    required this.getUnits,
    required this.draftCanConfirm,
    required this.selectedObject,
    required this.selectLevel,
    required this.showEditLevelDialog,
    required this.selectObject,
    required this.pickLevelAtElevation,
    required this.setActiveLevel,
    required this.deleteSelectedObject,
    required this.handleMoveLevelStart,
    required this.handleMoveWallTap,
    required this.handleMoveOpeningTap,
    required this.handleMoveElementStart,
    required this.wallDraftPoint,
    required this.syncWallArcDraft,
    required this.draftLinePoint,
    required this.resolveHostWall,
    required this.updateOpeningDraftPreview,
    required this.updateRoomPlacementPreview,
    required this.findWallNearPlanPoint,
    required this.syncOpeningDraft,
    required this.surfaceBoundarySnap,
    required this.syncSurfaceDraftPreview,
    required this.beginSurfaceBoundarySegment,
    required this.updateSectionDraftPreview,
    required this.handleSceneHover,
    required this.updateMoveLevelPreview,
    required this.updateMoveWallPreview,
    required this.updateMoveOpeningPreview,
    required this.updateSurfaceBoundarySegment,
    required this.handleBoundaryEditDragStart,
    required this.handleBoundaryEditDragUpdate,
    required this.handleBoundaryEditDragEnd,
    required this.commitWallArc,
    required this.commitWallRectangle,
    required this.commitWallDraft,
    required this.confirmDraft,
    required this.commitOpeningDraft,
    required this.commitSurfaceBoundarySegment,
    required this.commitSectionDraft,
    required this.commitStairDraft,
    required this.commitRoomPlacement,
    required this.clearDraft,
    required this.snapPoint,
    required this.setWallAxisKeepingJoins,
    required this.applySceneChange,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final ViewerDraftSessionController draftSession;
  final WallToolController wallTool;
  final OpeningToolController openingTool;
  final StairToolController stairTool;
  final SurfaceToolController surfaceTool;
  final RenderSceneViewportController viewportController;
  final UnifiedSceneMutationCoordinator mutationCoordinator;
  final BuildContext Function() getContext;
  final bool Function() isMounted;
  final RenderScene? Function() getScene;
  final int? Function() getActiveLevelId;
  final RenderSceneProjectionMode Function() getProjectionMode;
  final bool Function() getSnapDraftToGrid;
  final bool Function() isSurfaceAuthoring;
  final ProjectUnitSettings Function() getUnits;
  final bool Function() draftCanConfirm;
  final RenderSceneObject? Function(RenderScene? scene) selectedObject;
  final Future<void> Function(RenderSceneLevel level) selectLevel;
  final Future<void> Function(RenderSceneLevel level) showEditLevelDialog;
  final Future<void> Function(RenderSceneObject object) selectObject;
  final RenderSceneLevel? Function(RenderScene scene, RenderScenePoint point) pickLevelAtElevation;
  final Future<void> Function(int levelId) setActiveLevel;
  final Future<void> Function() deleteSelectedObject;
  final void Function(RenderScene scene, RenderScenePoint? modelPoint, {RenderSceneLevel? pickedLevel}) handleMoveLevelStart;
  final Future<void> Function(RenderScene scene, RenderSceneObject? wall, RenderScenePoint? point) handleMoveWallTap;
  final Future<void> Function(RenderScene scene, RenderSceneObject? opening, RenderScenePoint? point) handleMoveOpeningTap;
  final void Function(RenderScene scene, RenderSceneObject object, RenderScenePoint? point) handleMoveElementStart;
  final RenderScenePoint Function({required RenderScenePoint rawPoint, required RenderScenePoint? referenceStart}) wallDraftPoint;
  final void Function() syncWallArcDraft;
  final RenderScenePoint Function({int? excludeWallId, required RenderScenePoint rawPoint, required RenderScenePoint? referenceStart, bool useOrthogonalSnap}) draftLinePoint;
  final RenderSceneObject? Function(RenderScene scene, RenderSceneObject? preferredWall) resolveHostWall;
  final void Function({required bool announce, required RenderSceneObject hostWall, required RenderScenePoint point, required RenderScene scene}) updateOpeningDraftPreview;
  final void Function(RenderSceneTapDetails details) updateRoomPlacementPreview;
  final RenderSceneObject? Function(RenderScene scene, RenderScenePoint point) findWallNearPlanPoint;
  final void Function() syncOpeningDraft;
  final RenderScenePoint Function(RenderScenePoint rawPoint) surfaceBoundarySnap;
  final void Function() syncSurfaceDraftPreview;
  final void Function(RenderScenePoint start) beginSurfaceBoundarySegment;
  final void Function(RenderScenePoint start, RenderScenePoint end) updateSectionDraftPreview;
  final void Function(RenderSceneTapDetails details) handleSceneHover;
  final void Function({required RenderScene scene, required RenderScenePoint point}) updateMoveLevelPreview;
  final void Function({required RenderScene scene, required RenderSceneObject wall, required RenderScenePoint point}) updateMoveWallPreview;
  final void Function({required RenderScene scene, required RenderSceneObject opening, required RenderScenePoint point}) updateMoveOpeningPreview;
  final void Function(RenderScenePoint? point, {bool announce}) updateSurfaceBoundarySegment;
  final void Function(RenderScenePoint point) handleBoundaryEditDragStart;
  final void Function(RenderScenePoint point) handleBoundaryEditDragUpdate;
  final void Function() handleBoundaryEditDragEnd;
  final Future<void> Function() commitWallArc;
  final Future<void> Function() commitWallRectangle;
  final Future<void> Function({required bool autoContinue}) commitWallDraft;
  final Future<void> Function() confirmDraft;
  final Future<void> Function(RenderScene scene, RenderSceneObject hostWall) commitOpeningDraft;
  final Future<void> Function(RenderScenePoint? point) commitSurfaceBoundarySegment;
  final Future<void> Function(RenderScenePoint start, RenderScenePoint end) commitSectionDraft;
  final Future<void> Function() commitStairDraft;
  final Future<void> Function({RenderScenePoint? point}) commitRoomPlacement;
  final Future<void> Function() clearDraft;
  final RenderScenePoint Function(RenderScenePoint point) snapPoint;
  final Future<RenderSceneLoadResult> Function({required RenderSceneObject wall, required RenderScenePoint start, required RenderScenePoint end}) setWallAxisKeepingJoins;
  final Future<void> Function(RenderScene scene, {required String message}) applySceneChange;
  final void Function(VoidCallback fn) notifyState;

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

  Future<void> handleSceneSecondaryTap(RenderSceneTapDetails details) async {
    if (!isMounted()) return;

    final overlay =
        Overlay.of(getContext()).context.findRenderObject() as RenderBox?;

    final pickedLevel = details.pickedLevel;
    final tappedObject = details.pickedObject;
    if (pickedLevel != null && getProjectionMode().isElevation) {
      await selectLevel(pickedLevel);
      if (!isMounted()) return;
      final action = await _showContextActionMenu(
        details.globalPosition,
        overlay,
        const <PopupMenuEntry<String>>[
          PopupMenuItem<String>(value: 'edit_level', child: Text('Edit level')),
        ],
      );
      if (isMounted() && action == 'edit_level') {
        await showEditLevelDialog(pickedLevel);
      }
      return;
    }
    if (tappedObject != null) {
      await selectObject(tappedObject);
    }
    if (tappedObject == null && getProjectionMode().isElevation) {
      final scene = getScene();
      final level = scene == null
          ? null
          : pickLevelAtElevation(scene, details.modelPoint!);
      if (level != null) {
        await setActiveLevel(level.levelId);
        if (!isMounted()) return;
        final action = await _showContextActionMenu(
          details.globalPosition,
          overlay,
          const <PopupMenuEntry<String>>[
            PopupMenuItem<String>(
              value: 'edit_level',
              child: Text('Edit level'),
            ),
          ],
        );
        if (isMounted() && action == 'edit_level') {
          await showEditLevelDialog(level);
        }
        return;
      }
    }
    if (!isMounted()) return;

    final selected = tappedObject ?? selectedObject(getScene());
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
    final scene = getScene();
    if (scene == null) {
      return;
    }
    switch (draftSession.interactionMode) {
      case RenderSceneInteractionMode.select:
        final level = details.pickedLevel;
        if (level != null) {
          unawaited(selectLevel(level));
          handleMoveLevelStart(
            scene,
            details.modelPoint,
            pickedLevel: level,
          );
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
          } else if (object.isFamilyInstance) {
            handleMoveElementStart(scene, object, details.modelPoint);
          } else {
            unawaited(selectObject(object));
          }
        }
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
        final snapped = draftLinePoint(
          rawPoint: point,
          referenceStart: stairTool.start,
        );
        if (!stairTool.hasStart) {
          stairTool.begin(snapped);
        } else {
          stairTool.preview(snapped);
        }
        viewportController.setWallDraft(stairTool.start, stairTool.end);
        return;
      case RenderSceneInteractionMode.addSection:
        final point = details.modelPoint;
        if (point == null) return;
        final snapped = getSnapDraftToGrid() ? snapPoint(point) : point;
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
      case RenderSceneInteractionMode.moveWall:
        handleMoveWallTap(scene, details.pickedObject, details.modelPoint);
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
    final scene = getScene();
    final point = details.modelPoint;
    if (scene == null || point == null) {
      return;
    }
    if (details.pointerCount > 1) {
      return;
    }
    switch (draftSession.interactionMode) {
      case RenderSceneInteractionMode.select:
        if (draftSession.draftMoveLevelId != null) {
          updateMoveLevelPreview(scene: scene, point: point);
        } else {
          final target = draftSession.draftMoveTarget;
          if (target?.kindKey == 'wall') {
            updateMoveWallPreview(scene: scene, wall: target!, point: point);
          } else if (target?.kindKey == 'door' || target?.kindKey == 'window') {
            updateMoveOpeningPreview(
                scene: scene, opening: target!, point: point);
          } else if (target?.isFamilyInstance == true) {
            final anchor = draftSession.moveAnchorPoint;
            if (anchor != null) {
              final snapResult = FamilyWallSnapping.snapPoint(
                scene: scene,
                target: target!,
                rawPoint: point,
                anchorPoint: anchor,
                activeLevelId: getActiveLevelId(),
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
                  'O‘yiq: ${getUnits().formatLength(openingTool.widthMeters)} × ${getUnits().formatLength(openingTool.heightMeters)}. Finish tugmasini bosing.';
            });
          }
        }
        return;
      case RenderSceneInteractionMode.addRoom:
        updateRoomPlacementPreview(details);
        return;
      case RenderSceneInteractionMode.addWall:
      case RenderSceneInteractionMode.addFloor:
      case RenderSceneInteractionMode.addCeiling:
      case RenderSceneInteractionMode.addRoof:
      case RenderSceneInteractionMode.addStair:
        if ((draftSession.interactionMode == RenderSceneInteractionMode.addFloor ||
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
          final snapped = getSnapDraftToGrid() ? snapPoint(point) : point;
          updateSectionDraftPreview(start, snapped);
        }
        return;
      default:
        return;
    }
  }

  Future<void> handleSceneDragEnd(RenderSceneTapDetails details) async {
    switch (draftSession.interactionMode) {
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
        final scene = getScene();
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
                'O‘yiq uzunligi: ${getUnits().formatLength(openingTool.widthMeters)}. Balandlikni sozlang va Yakunlash (Finish) tugmasini bosing.';
          });
        }
        return;
      case RenderSceneInteractionMode.addRoom:
        updateRoomPlacementPreview(details);
        await commitRoomPlacement(point: details.modelPoint);
        return;
      case RenderSceneInteractionMode.addFloor:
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
        // Stair paths are tap-to-place points, not one continuous drag.  The
        // viewport normally routes this mode through onSceneTap; keep this
        // guard for native/fallback gesture implementations that still emit
        // a drag end so an incomplete L/U path can never be committed.
        if (stairTool.hasCompleteLayout) {
          await commitStairDraft();
        } else if (isMounted()) {
          notifyState(() {
            uiController.editStatusMessage =
                'Stair path is incomplete: add ${stairTool.requiredPointCount - stairTool.pathPoints.length} more point(s).';
          });
        }
        return;
      case RenderSceneInteractionMode.addSection:
        final point = details.modelPoint;
        if (point != null && draftSession.draftSectionStart != null) {
          final snapped = getSnapDraftToGrid() ? snapPoint(point) : point;
          draftSession.draftSectionEnd = snapped;
        }
        final start = draftSession.draftSectionStart;
        final end = draftSession.draftSectionEnd;
        if (start != null && end != null && start.distanceTo(end) >= 0.3) {
          await commitSectionDraft(start, end);
        }
        return;
      case RenderSceneInteractionMode.select:
        await _commitSelectModeDragEnd();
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

  Future<void> _commitSelectModeDragEnd() async {
    if (draftSession.draftMoveLevelId != null && draftSession.draftWallEnd != null) {
      final levelId = draftSession.draftMoveLevelId!;
      final elevation = draftSession.draftWallEnd!.z;
      await mutationCoordinator.execute(
        scene: getScene(),
        message:
            'Level elevation updated to ${getUnits().formatLength(elevation)}.',
        engineAction: (commands) => commands.moveLevelElevation(
          levelId: levelId,
          elevationMeters: elevation,
        ),
        fallbackAction: (s) => RenderSceneEditor.setLevelElevation(
          scene: s,
          levelId: levelId,
          elevationMeters: elevation,
        ),
      );
      await clearDraft();
      return;
    }
    if (draftSession.draftMoveTarget?.kindKey == 'wall' &&
        draftSession.draftWallArcGeometry != null &&
        draftSession.draftMoveTarget?.elementId != null) {
      final wall = draftSession.draftMoveTarget!;
      final geometry = draftSession.draftWallArcGeometry!;
      await mutationCoordinator.execute(
        scene: getScene(),
        message: 'Curved wall updated.',
        engineAction: (commands) => commands.setCurvedWallGeometry(
          wallId: wall.elementId!,
          geometry: geometry,
        ),
        fallbackAction: (s) => RenderSceneEditor.setCurvedWallGeometry(
          scene: s,
          wall: wall,
          geometry: geometry,
        ),
        authoritativeFallback: true,
      );
      await clearDraft();
      return;
    }
    if (draftSession.draftMoveTarget?.kindKey == 'wall' &&
        draftSession.draftWallStart != null &&
        draftSession.draftWallEnd != null) {
      final wall = draftSession.draftMoveTarget!;
      if (wall.elementId != null) {
        await mutationCoordinator.execute(
          scene: getScene(),
          message: 'Wall moved.',
          engineAction: (_) => setWallAxisKeepingJoins(
            wall: wall,
            start: draftSession.draftWallStart!,
            end: draftSession.draftWallEnd!,
          ),
          fallbackAction: (s) => RenderSceneEditor.setWallAxis(
            scene: s,
            wall: wall,
            start: draftSession.draftWallStart!,
            end: draftSession.draftWallEnd!,
          ),
        );
      } else if (getScene() != null) {
        final nextScene = RenderSceneEditor.setWallAxis(
          scene: getScene()!,
          wall: wall,
          start: draftSession.draftWallStart!,
          end: draftSession.draftWallEnd!,
        );
        await applySceneChange(nextScene, message: 'Wall moved.');
      }
      await clearDraft();
      return;
    }
    if ((draftSession.draftMoveTarget?.kindKey == 'door' ||
            draftSession.draftMoveTarget?.kindKey == 'window') &&
        draftSession.draftMoveTarget?.elementId != null) {
      final opening = draftSession.draftMoveTarget!;
      await mutationCoordinator.execute(
        scene: getScene(),
        message: '${prettySceneKind(opening.kind)} moved.',
        engineAction: (commands) => commands.updateOpening(
          object: opening,
          offsetMeters: openingTool.offsetMeters,
          widthMeters: openingTool.widthMeters,
          heightMeters: openingTool.heightMeters,
          sillHeightMeters: openingTool.sillHeightMeters,
        ),
      );
      await clearDraft();
      return;
    }
    if (draftSession.draftMoveTarget?.isFamilyInstance == true &&
        draftSession.draftMoveTarget?.elementId != null &&
        draftSession.moveAnchorPoint != null &&
        draftSession.draftMoveElementPoint != null) {
      final target = draftSession.draftMoveTarget!;
      final delta = draftSession.draftMoveElementPoint! - draftSession.moveAnchorPoint!;
      if (delta.x.abs() > 1e-6 || delta.y.abs() > 1e-6) {
        await mutationCoordinator.execute(
          scene: getScene(),
          message: '${prettySceneKind(target.kind)} moved.',
          engineAction: (commands) => commands.moveElement(
            elementId: target.elementId!,
            deltaX: delta.x,
            deltaY: delta.y,
          ),
        );
      }
      await clearDraft();
    }
  }

}
