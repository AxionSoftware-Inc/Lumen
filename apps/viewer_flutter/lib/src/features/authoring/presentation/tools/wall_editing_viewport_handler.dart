import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/application/engine/viewer_engine_contracts.dart';
import '../../../../core/application/engine/viewer_project_session.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../elements/application/opening_element_parameters.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../application/authoring_command_service.dart';
import '../../application/geometry/opening_authoring_geometry.dart';
import '../../application/geometry/plan_sketch_geometry.dart';
import '../../application/geometry/wall_authoring_geometry.dart';
import '../../application/scene/render_scene_editor.dart';
import '../viewer_draft_session_controller.dart';
import 'opening_tool_controller.dart';
import 'surface_tool_controller.dart';
import 'trim_extend_tool_controller.dart';
import 'wall_tool_controller.dart';

/// Handles wall, opening, level move, trim/extend, and surface tap viewport
/// editing gestures.
class WallEditingViewportHandler {
  const WallEditingViewportHandler({
    required this.uiController,
    required this.draftSession,
    required this.openingTool,
    required this.surfaceTool,
    required this.trimTool,
    required this.viewportController,
    required this.authoringCommands,
    required this.isMounted,
    required this.getScene,
    required this.getActiveLevelId,
    required this.getUnits,
    required this.getSnapDraftToGrid,
    required this.isEngineBacked,
    required this.getEngineRepository,
    required this.draftCanConfirm,
    required this.levelDraftEndpointsForElevation,
    required this.selectObject,
    required this.primeOpeningDraftFromObject,
    required this.snapDouble,
    required this.wallSnapIndexFor,
    required this.snapPoint,
    required this.selectedObject,
    required this.draftLinePoint,
    required this.syncOpeningDraft,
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
  final ViewerDraftSessionController draftSession;
  final OpeningToolController openingTool;
  final SurfaceToolController surfaceTool;
  final TrimExtendToolController trimTool;
  final RenderSceneViewportController viewportController;
  final AuthoringCommandService authoringCommands;
  final bool Function() isMounted;
  final RenderScene? Function() getScene;
  final int? Function() getActiveLevelId;
  final ProjectUnitSettings Function() getUnits;
  final bool Function() getSnapDraftToGrid;
  final bool Function() isEngineBacked;
  final ViewerEngineSession? Function() getEngineRepository;
  final bool Function() draftCanConfirm;
  final (RenderScenePoint, RenderScenePoint) Function(RenderScene scene, double elevationMeters) levelDraftEndpointsForElevation;
  final Future<void> Function(RenderSceneObject object) selectObject;
  final void Function(RenderSceneObject object) primeOpeningDraftFromObject;
  final double Function(double value, [double step]) snapDouble;
  final WallSnapIndex? Function({int? excludeWallId}) wallSnapIndexFor;
  final RenderScenePoint Function(RenderScenePoint point) snapPoint;
  final RenderSceneObject? Function(RenderScene? scene) selectedObject;
  final RenderScenePoint Function({int? excludeWallId, required RenderScenePoint rawPoint, required RenderScenePoint? referenceStart, bool useOrthogonalSnap}) draftLinePoint;
  final void Function() syncOpeningDraft;
  final RenderSceneObject? Function(RenderScene scene, RenderScenePoint point, {double toleranceMeters}) findWallNearPlanPoint;
  final Future<void> Function(RenderSceneLoadResult result, {required String message}) applyEngineSceneResult;
  final Future<void> Function(RenderScene scene, {required String message}) applySceneChange;
  final Future<void> Function() clearDraft;
  final RenderSceneObject? Function(RenderScenePoint point, Set<String> kinds, double tolerance) resolvePlanPick;
  final void Function(RenderScenePoint start) beginSurfaceBoundarySegment;
  final Future<void> Function(RenderScenePoint? point) commitSurfaceBoundarySegment;
  final Future<void> Function() confirmDraft;
  final void Function(RenderScene scene) syncSurfaceDraftFromWalls;
  final void Function() syncSurfaceDraftPreview;
  final void Function(RenderScenePoint rawPoint) handleBoundaryEditDragStart;
  final void Function() handleBoundaryEditDragEnd;
  final void Function(VoidCallback fn) notifyState;

  void updateMoveLevelPreview({
    required RenderScene scene,
    required RenderScenePoint point,
  }) {
    final levelId = draftSession.draftMoveLevelId;
    final originalElevation = draftSession.moveLevelOriginalElevation;
    if (levelId == null || originalElevation == null) {
      return;
    }
    final nextElevation = snapDouble(point.z, 0.1);
    final preview = levelDraftEndpointsForElevation(scene, nextElevation);
    notifyState(() {
      draftSession.draftWallStart = preview.$1;
      draftSession.draftWallEnd = preview.$2;
      uiController.editStatusMessage =
          'Level move preview: ${getUnits().formatLength(nextElevation)}';
    });
    viewportController.setWallDraft(preview.$1, preview.$2);
  }

  Future<void> handleMoveOpeningTap(
    RenderScene scene,
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) async {
    final selected = selectedObject(scene);
    final opening = (tappedObject != null &&
            (tappedObject.kindKey == 'door' ||
                tappedObject.kindKey == 'window'))
        ? tappedObject
        : ((selected != null &&
                (selected.kindKey == 'door' || selected.kindKey == 'window'))
            ? selected
            : null);
    if (opening == null) {
      notifyState(() {
        uiController.editStatusMessage =
            'Select a door or window before moving an opening.';
      });
      return;
    }
    if (draftSession.draftMoveTarget?.elementId != opening.elementId) {
      await selectObject(opening);
    }
    final hostWallId = OpeningElementParameters.fromObject(opening).hostWallId;
    final hostWall = hostWallId == null ? null : scene.objectById(hostWallId);
    if (hostWall == null || hostWall.kindKey != 'wall') {
      notifyState(() {
        uiController.editStatusMessage = 'Opening host wall topilmadi.';
      });
      return;
    }

    if (draftSession.moveAnchorPoint == null) {
      primeOpeningDraftFromObject(opening);
      final anchor = modelPoint ??
          RenderSceneEditor.openingCenterPoint(
            hostWall: hostWall,
            offsetMeters: openingTool.offsetMeters,
          );
      if (anchor == null) {
        return;
      }
      notifyState(() {
        draftSession.draftMoveTarget = opening;
        openingTool.setHostWall(hostWall);
        draftSession.moveAnchorPoint = anchor;
        uiController.editStatusMessage =
            'Opening move preview started. Drag along the wall and tap Confirm.';
      });
      syncOpeningDraft();
      return;
    }

    if (draftCanConfirm()) {
      await confirmDraft();
    }
  }

  void updateMoveWallPreview({
    required RenderScene scene,
    required RenderSceneObject wall,
    required RenderScenePoint point,
  }) {
    final anchor = draftSession.moveAnchorPoint;
    final originalStart = draftSession.moveWallOriginalStart;
    final originalEnd = draftSession.moveWallOriginalEnd;
    if (anchor == null || originalStart == null || originalEnd == null) {
      return;
    }
    final originalArc = RenderSceneEditor.wallArcGeometry(wall);
    if (originalArc != null && originalArc.points.length >= 3) {
      final originalControl =
          originalArc.points[originalArc.points.length ~/ 2];
      RenderScenePoint control;
      if (draftSession.wallMoveMode == WallMoveMode.translate) {
        final constrainedPoint = WallAuthoringGeometry.projectToWallNormal(
          point,
          anchor: anchor,
          start: originalStart,
          end: originalEnd,
        );
        final delta = constrainedPoint - anchor;
        control = originalControl + delta;
      } else if (draftSession.wallMoveMode == WallMoveMode.startHandle) {
        var nextStart = draftLinePoint(
          rawPoint: point,
          referenceStart: originalEnd,
          excludeWallId: wall.elementId,
        );
        nextStart = WallAuthoringGeometry.snapMovedWallPoint(
          scene,
          wall,
          nextStart,
          originalStart,
          snapIndex: wallSnapIndexFor(excludeWallId: wall.elementId),
        );
        final nextArc = WallAuthoringGeometry.arcFromThreePoints(
          first: nextStart,
          second: originalEnd,
          bend: originalControl,
        );
        if (nextArc == null) return;
        draftSession.draftWallArcGeometry = nextArc;
        viewportController.setWallArcDraft(
          RenderSceneWallArcDraft(
            start: nextArc.start,
            end: nextArc.end,
            control: originalControl,
            center: nextArc.center,
            points: nextArc.points,
          ),
        );
        return;
      } else if (draftSession.wallMoveMode == WallMoveMode.endHandle) {
        var nextEnd = draftLinePoint(
          rawPoint: point,
          referenceStart: originalStart,
          excludeWallId: wall.elementId,
        );
        nextEnd = WallAuthoringGeometry.snapMovedWallPoint(
          scene,
          wall,
          nextEnd,
          originalEnd,
          snapIndex: wallSnapIndexFor(excludeWallId: wall.elementId),
        );
        final nextArc = WallAuthoringGeometry.arcFromThreePoints(
          first: originalStart,
          second: nextEnd,
          bend: originalControl,
        );
        if (nextArc == null) return;
        draftSession.draftWallArcGeometry = nextArc;
        viewportController.setWallArcDraft(
          RenderSceneWallArcDraft(
            start: nextArc.start,
            end: nextArc.end,
            control: originalControl,
            center: nextArc.center,
            points: nextArc.points,
          ),
        );
        return;
      } else {
        // The midpoint is the true third point of the circular authoring
        // gesture. Do not convert it into a line move or tessellated walls.
        control = point;
      }
      final nextArc = WallAuthoringGeometry.arcFromThreePoints(
        first: originalStart,
        second: originalEnd,
        bend: control,
      );
      if (nextArc == null) return;
      draftSession.draftWallArcGeometry = nextArc;
      viewportController.setWallArcDraft(
        RenderSceneWallArcDraft(
          start: nextArc.start,
          end: nextArc.end,
          control: control,
          center: nextArc.center,
          points: nextArc.points,
        ),
      );
      return;
    }
    RenderScenePoint nextStart;
    RenderScenePoint nextEnd;
    // A body drag is a wall offset: movement along the wall changes neither
    // its length nor its position in the useful direction. Endpoint handles
    // are different: the selected wall endpoint may move freely, while the
    // native transaction keeps every joined neighbor fixed and rebuilds the
    // new intersection.
    final constrainedPoint = draftSession.wallMoveMode == WallMoveMode.translate
        ? WallAuthoringGeometry.projectToWallNormal(
            point,
            anchor: anchor,
            start: originalStart,
            end: originalEnd,
          )
        : point;
    final wallSnapIndex = wallSnapIndexFor(
      excludeWallId: wall.elementId,
    );
    if (draftSession.wallMoveMode == WallMoveMode.translate) {
      // Snap the grabbed point once, then apply one shared delta to both
      // endpoints. Snapping each endpoint independently changes the wall's
      // angle and is the source of the old one-edge/diagonal jump.
      final snappedPoint = WallAuthoringGeometry.snapMovedWallPoint(
        scene,
        wall,
        constrainedPoint,
        anchor,
        snapToGrid: false,
        snapIndex: wallSnapIndex,
      );
      final rawDelta = WallAuthoringGeometry.projectToWallNormal(
            snappedPoint,
            anchor: anchor,
            start: originalStart,
            end: originalEnd,
          ) -
          anchor;
      final delta = WallAuthoringGeometry.clampWallTranslationDelta(
        scene: scene,
        wall: wall,
        originalStart: originalStart,
        originalEnd: originalEnd,
        delta: rawDelta,
      );
      nextStart = RenderScenePoint(
        x: originalStart.x + delta.x,
        y: originalStart.y + delta.y,
        z: originalStart.z,
      );
      nextEnd = RenderScenePoint(
        x: originalEnd.x + delta.x,
        y: originalEnd.y + delta.y,
        z: originalEnd.z,
      );
    } else {
      final isStart = draftSession.wallMoveMode == WallMoveMode.startHandle;
      final fixedPoint = isStart ? originalEnd : originalStart;
      final originalMoved = isStart ? originalStart : originalEnd;

      var candidate = draftLinePoint(
        rawPoint: constrainedPoint,
        referenceStart: fixedPoint,
        excludeWallId: wall.elementId,
      );

      // 1. First priority: Check for adjoining wall snap (corners, T-junctions, endpoints)
      final directSnap = WallAuthoringGeometry.snapMovedWallPoint(
        scene,
        wall,
        candidate,
        originalMoved,
        toleranceMeters: 0.50,
        snapIndex: wallSnapIndex,
      );

      bool isWallJoinSnap(RenderScenePoint pt) {
        if (wallSnapIndex == null) return false;
        for (final seg in wallSnapIndex.segments) {
          if (seg.start.distanceTo(pt) <= 0.08 || seg.end.distanceTo(pt) <= 0.08) {
            return true;
          }
          final ax = seg.end.x - seg.start.x;
          final ay = seg.end.y - seg.start.y;
          final lenSq = ax * ax + ay * ay;
          if (lenSq > 1e-6) {
            final t = (((pt.x - seg.start.x) * ax + (pt.y - seg.start.y) * ay) / lenSq).clamp(0.0, 1.0);
            final px = seg.start.x + t * ax;
            final py = seg.start.y + t * ay;
            final d = math.sqrt((pt.x - px) * (pt.x - px) + (pt.y - py) * (pt.y - py));
            if (d <= 0.04) return true;
          }
        }
        return false;
      }

      if (candidate.distanceTo(directSnap) <= 0.50 && isWallJoinSnap(directSnap)) {
        // Successfully snapped to an adjoining wall or corner
        candidate = directSnap;
      } else {
        // 2. Second priority: Straight extension/shortening along original wall axis:
        final origAxis = originalMoved - fixedPoint;
        final origLen = origAxis.distanceTo(RenderScenePoint.zero());
        var usedAxisSnap = false;
        if (origLen > 0.05) {
          final unitX = origAxis.x / origLen;
          final unitY = origAxis.y / origLen;
          final vx = candidate.x - fixedPoint.x;
          final vy = candidate.y - fixedPoint.y;
          final projDist = vx * unitX + vy * unitY;
          if (projDist > 0.10) {
            final onAxis = RenderScenePoint(
              x: fixedPoint.x + unitX * projDist,
              y: fixedPoint.y + unitY * projDist,
              z: fixedPoint.z,
            );
            if (candidate.distanceTo(onAxis) <= 0.35) {
              candidate = onAxis;
              usedAxisSnap = true;
            }
          }
        }

        // 3. Third priority: Orthogonal 90-degree snap if near axis
        if (!usedAxisSnap) {
          final dx = (candidate.x - fixedPoint.x).abs();
          final dy = (candidate.y - fixedPoint.y).abs();
          if (dy <= 0.30 && dx > 0.3) {
            candidate = RenderScenePoint(
              x: candidate.x,
              y: fixedPoint.y,
              z: fixedPoint.z,
            );
          } else if (dx <= 0.30 && dy > 0.3) {
            candidate = RenderScenePoint(
              x: fixedPoint.x,
              y: candidate.y,
              z: fixedPoint.z,
            );
          }
        }
      }

      // Prevent collapsing wall to zero length
      if (candidate.distanceTo(fixedPoint) < 0.20) {
        final dir = candidate - fixedPoint;
        final len = dir.distanceTo(RenderScenePoint.zero());
        if (len > 1e-4) {
          candidate = fixedPoint + dir.scale(0.20 / len);
        } else {
          candidate = fixedPoint + const RenderScenePoint(x: 0.20, y: 0.0, z: 0.0);
        }
      }

      if (isStart) {
        nextStart = candidate;
        nextEnd = originalEnd;
      } else {
        nextStart = originalStart;
        nextEnd = candidate;
      }
    }
    // The viewport controller owns this transient draft. Avoid rebuilding the
    // whole editor for every pointer sample on a tablet.
    draftSession.draftWallStart = nextStart;
    draftSession.draftWallEnd = nextEnd;
    final updates = RenderSceneEditor.wallAxisUpdatesForJoin(
      scene: scene,
      wall: wall,
      start: nextStart,
      end: nextEnd,
    );
    final joinedList = updates.entries
        .where((entry) => entry.key != wall.elementId)
        .map((entry) => (start: entry.value.start, end: entry.value.end))
        .toList(growable: false);
    viewportController.setWallDraft(
      nextStart,
      nextEnd,
      joinedWalls: joinedList.isEmpty ? null : joinedList,
    );
  }

  Future<RenderSceneLoadResult> setWallAxisKeepingJoins({
    required RenderSceneObject wall,
    required RenderScenePoint start,
    required RenderScenePoint end,
  }) async {
    // The native repository applies endpoint-connected walls atomically and
    // rebuilds joins once. Sending the derived neighbours one by one caused
    // the first mutation to invalidate the join used by the next one.
    return authoringCommands.setWallAxis(
      wallId: wall.elementId!,
      start: start,
      end: end,
    );
  }

  void updateMoveOpeningPreview({
    required RenderScene scene,
    required RenderSceneObject opening,
    required RenderScenePoint point,
  }) {
    final hostWall = openingTool.hostWall;
    if (hostWall == null) {
      return;
    }
    updateOpeningDraftPreview(
      scene: scene,
      hostWall: hostWall,
      point: point,
      announce: false,
    );
  }

  void updateOpeningDraftPreview({
    required RenderScene scene,
    required RenderSceneObject hostWall,
    required RenderScenePoint point,
    required bool announce,
  }) {
    final isWallOpening =
        draftSession.interactionMode == RenderSceneInteractionMode.addWallOpening;
    final kind = isWallOpening
        ? 'Opening'
        : (draftSession.interactionMode == RenderSceneInteractionMode.addDoor ||
                (draftSession.interactionMode == RenderSceneInteractionMode.moveOpening &&
                    draftSession.draftMoveTarget?.kindKey == 'door')
            ? 'Door'
            : 'Window');
    final effectiveSill = (isWallOpening || kind == 'Window')
        ? openingTool.sillHeightMeters
        : 0.0;
    if (RenderSceneEditor.isGlassWall(scene, hostWall)) {
      if (announce) {
        notifyState(() {
          openingTool.setHostWall(hostWall);
          uiController.editStatusMessage = RenderSceneQueries.glassWallOpeningMessage;
        });
      } else {
        openingTool.setHostWall(hostWall);
      }
      viewportController.setOpeningDraft(
        RenderSceneOpeningDraft(
          kind: kind,
          hostWallId: hostWall.elementId,
          offsetMeters: 0.0,
          widthMeters: openingTool.widthMeters,
          heightMeters: openingTool.heightMeters,
          sillHeightMeters: effectiveSill,
          valid: false,
          message: RenderSceneQueries.glassWallOpeningMessage,
        ),
      );
      return;
    }

    // Project onto the host axis before applying grid snapping. Global X/Y
    // snapping can otherwise move a touch to the opposite end of a wall.
    final placement = OpeningAuthoringGeometry.preview(
      hostWall: hostWall,
      point: point,
      widthMeters: openingTool.widthMeters,
      heightMeters: openingTool.heightMeters,
      sillHeightMeters: effectiveSill,
      snapToGrid: getSnapDraftToGrid(),
    );
    if (placement == null) {
      if (announce) {
        notifyState(() {
          uiController.editStatusMessage = 'Unable to compute wall-local offset.';
        });
      }
      return;
    }

    final snappedOffset = placement.offsetMeters;
    final valid = placement.valid;
    final validationMessage = OpeningAuthoringGeometry.validationMessage(
      hostWall: hostWall,
      offsetMeters: snappedOffset,
      widthMeters: openingTool.widthMeters,
      heightMeters: openingTool.heightMeters,
      sillHeightMeters: effectiveSill,
    );
    final sameWall = openingTool.hostWall?.elementId == hostWall.elementId;
    final sameOffset = (openingTool.offsetMeters - snappedOffset).abs() < 1e-6;
    if (!announce && sameWall && sameOffset) {
      return;
    }

    if (announce) {
      notifyState(() {
        openingTool.setHostWall(hostWall);
        openingTool.setOffset(snappedOffset);
        uiController.editStatusMessage = valid
            ? '$kind preview on wall #${hostWall.elementId}'
            : (validationMessage ?? '$kind dimensions are invalid.');
      });
    } else {
      // These are transactional drag fields. The lightweight viewport
      // overlay is the only consumer during a pointer move; rebuilding the
      // whole workspace here makes an opening drag queue stale frames.
      openingTool.setHostWall(hostWall);
      openingTool.setOffset(snappedOffset);
    }

    viewportController.setOpeningDraft(
      RenderSceneOpeningDraft(
        kind: kind,
        hostWallId: hostWall.elementId,
        offsetMeters: snappedOffset,
        widthMeters: openingTool.widthMeters,
        heightMeters: openingTool.heightMeters,
        sillHeightMeters: effectiveSill,
        valid: valid,
        message: valid
            ? 'Ready to create $kind.'
            : (validationMessage ?? 'Adjust the opening dimensions.'),
      ),
    );
  }

  Future<void> handleTrimExtendTap(
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) async {
    if (tappedObject == null || tappedObject.kindKey != 'wall') {
      notifyState(() {
        uiController.editStatusMessage = 'Tap a wall near the endpoint to trim or extend.';
      });
      return;
    }
    final start = RenderSceneEditor.wallStartPoint(tappedObject);
    final end = RenderSceneEditor.wallEndPoint(tappedObject);
    if (start == null || end == null || tappedObject.elementId == null) {
      notifyState(() {
        uiController.editStatusMessage = 'The selected wall has no editable axis geometry.';
      });
      return;
    }
    final touchPoint =
        modelPoint ?? RenderSceneEditor.wallCenterPoint(tappedObject) ?? start;
    trimTool.selectWall(
      wall: tappedObject,
      axis: PlanSketchLine(start: start, end: end),
      touchPoint: touchPoint,
    );
    await selectObject(tappedObject);
    await viewportController
        .highlightElement(tappedObject.elementId!.toString());
    if (!isMounted()) return;
    notifyState(() {
      uiController.editStatusMessage = trimTool.message;
      uiController.statusMessage = trimTool.message;
    });
  }

  Future<void> commitTrimExtend() async {
    final first = trimTool.first;
    final second = trimTool.second;
    final preview = trimTool.preview;
    final firstId = first?.wall.elementId;
    final secondId = second?.wall.elementId;
    if (first == null ||
        second == null ||
        preview == null ||
        firstId == null ||
        secondId == null) {
      notifyState(() {
        uiController.editStatusMessage =
            'First select two walls near the endpoints to trim or extend.';
      });
      return;
    }
    if (!isEngineBacked() || getEngineRepository() == null) {
      notifyState(() {
        uiController.editStatusMessage =
            'Trim / Extend productionda engine-backed transaction talab qiladi.';
      });
      return;
    }
    try {
      final result = await authoringCommands.trimExtendWalls(
        firstWallId: firstId,
        firstUsesStart: first.endpoint == PlanSketchEndpoint.start,
        secondWallId: secondId,
        secondUsesStart: second.endpoint == PlanSketchEndpoint.start,
      );
      await applyEngineSceneResult(
        result,
        message: 'Walls trimmed/extended and auto-joined.',
      );
      await clearDraft();
      await viewportController.selectElement(firstId.toString());
    } catch (error) {
      if (!isMounted()) return;
      notifyState(() {
        uiController.editStatusMessage = 'Trim / Extend failed: $error';
      });
    }
  }

  Future<void> handleSurfaceTap(
    RenderScene scene,
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) async {
    if (surfaceTool.drawMode == RenderSceneSurfaceDrawMode.autoRoom &&
        _surfaceSupportsRoomAutoPick) {
      var detectedScene = RenderSceneEditor.detectRooms(scene);
      // The engine room graph is authoritative and already understands
      // interior partitions/T-junctions. It is computed only when Auto Room
      // is invoked, keeping normal viewport navigation lightweight.
      final repository = getEngineRepository();
      if (isEngineBacked() && repository != null) {
        try {
          final detected = await authoringCommands.detectRooms();
          if (detected.scene != null) {
            detectedScene = detected.scene!;
          }
        } catch (_) {
          // Legacy engines can still use the local closed-cell detector.
        }
      }
      var room = tappedObject?.kindKey == 'room'
          ? tappedObject
          : (modelPoint == null
              ? null
              : RenderSceneEditor.roomContainingPoint(
                  detectedScene,
                  modelPoint,
                  levelId: getActiveLevelId(),
                ));
      if (room != null &&
          RenderSceneEditor.roomBoundaryWallIds(room).length < 3 &&
          modelPoint != null) {
        room = RenderSceneEditor.roomContainingPoint(
          detectedScene,
          modelPoint,
          levelId: getActiveLevelId(),
        );
      }
      if (room == null) {
        notifyState(() {
          uiController.editStatusMessage =
              'Tap inside a room enclosed by walls. Auto Room will find it.';
        });
        return;
      }
      final boundaryWallIds = RenderSceneEditor.roomBoundaryWallIds(room);
      final polygon = RenderSceneEditor.roomBoundaryPolygon(
        detectedScene,
        room,
      );
      if (isEngineBacked() &&
          repository != null &&
          getActiveLevelId() != null &&
          boundaryWallIds.length >= 3 &&
          polygon != null &&
          polygon.length >= 3) {
        // Legacy/imported documents may still have no layered assembly. The
        // native document supports assemblyId=0 and creates a valid plain
        // slab in that case; do not make Finish a no-op when that optional
        // catalog entry is absent.
        final assemblyId =
            draftSession.interactionMode == RenderSceneInteractionMode.addFloor &&
                    surfaceTool.floorAssemblyId != 0
                ? surfaceTool.floorAssemblyId
                : await authoringCommands.defaultAssemblyId(
                      draftSession.interactionMode == RenderSceneInteractionMode.addFloor
                          ? 'Floor'
                          : 'Ceiling',
                    ) ??
                    0;
        try {
          final result = await authoringCommands.createProfile(
            targetKind: surfaceTargetKind(),
            draftMode: 3,
            levelId: getActiveLevelId()!,
            points: polygon,
            wallIds: const <int>[],
            closed: true,
            thicknessMeters: surfaceTool.thicknessMeters,
            heightMeters: surfaceTool.heightMeters,
            verticalOffsetMeters:
                draftSession.interactionMode == RenderSceneInteractionMode.addFloor
                    ? surfaceTool.floorTopMeters
                    : surfaceTool.ceilingOffsetMeters,
            assemblyId: assemblyId,
          );
          final createdId = authoringCommands.lastCreatedElementId;
          final created =
              createdId == null ? null : result.scene?.objectById(createdId);
          if (created == null) {
            throw StateError(
                'Engine ${surfaceKindLabel()} yaratganini tasdiqlamadi.');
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
        if (polygon == null || polygon.length < 3) {
          notifyState(() {
            uiController.editStatusMessage =
                'The room contour is open or the wall geometry is insufficient.';
          });
          return;
        }
        final nextScene =
            draftSession.interactionMode == RenderSceneInteractionMode.addFloor
                ? RenderSceneEditor.addFloorFromPolygon(
                    scene: scene,
                    polygon: polygon,
                    thicknessMeters: surfaceTool.thicknessMeters,
                    topElevationMeters: surfaceTool.floorTopMeters,
                    levelId: room.levelId ?? getActiveLevelId(),
                  )
                : RenderSceneEditor.addCeilingFromPolygon(
                    scene: scene,
                    polygon: polygon,
                    thicknessMeters: surfaceTool.thicknessMeters,
                    heightMeters: surfaceTool.ceilingOffsetMeters,
                    levelId: room.levelId ?? getActiveLevelId(),
                  );
        await applySceneChange(
          nextScene,
          message: '${surfaceKindLabel()} created by Auto Room.',
        );
        final created =
            nextScene.objects.isNotEmpty ? nextScene.objects.last : null;
        if (created != null) {
          await viewportController
              .selectElement(created.elementId?.toString());
          await viewportController.highlightElement(
            created.elementId?.toString(),
          );
        }
      }
      await clearDraft();
      return;
    }

    if (surfaceTool.drawMode == RenderSceneSurfaceDrawMode.pickWalls) {
      // Native Filament owns the visible plan camera on Android, so its ray
      // hit-test must be preferred while Pick Walls is active. Flutter's
      // logical-pixel projection can differ from the PlatformView's physical
      // camera scale on a large blank workspace; use the model-space search as
      // a fallback for platforms without a native hit result.
      // In a top-down plan the wall is a thin line, while the native Android
      // view and the Flutter overlay can have slightly different physical
      // pixel scales. Resolve Pick Walls from the model-space tap first. The
      // projected object is only a fallback; otherwise a neighbouring wall
      // can win the hit-test and leave Finish disabled even though the user
      // visibly tapped the wall under their finger.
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
      if (wallId != null) {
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
        return;
      }
    }

    if (surfaceTool.drawMode == RenderSceneSurfaceDrawMode.pickWalls) {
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
      return;
    }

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

  String surfaceKindKey() {
    return switch (draftSession.interactionMode) {
      RenderSceneInteractionMode.addFloor => 'floor',
      RenderSceneInteractionMode.addCeiling => 'ceiling',
      RenderSceneInteractionMode.addRoof => 'roof',
      _ => 'surface',
    };
  }

  String surfaceKindLabel() {
    return switch (draftSession.interactionMode) {
      RenderSceneInteractionMode.addFloor => 'floor',
      RenderSceneInteractionMode.addCeiling => 'ceiling',
      RenderSceneInteractionMode.addRoof => 'roof',
      _ => 'surface',
    };
  }

  int surfaceTargetKind() {
    return switch (draftSession.interactionMode) {
      RenderSceneInteractionMode.addFloor => 1,
      RenderSceneInteractionMode.addCeiling => 2,
      RenderSceneInteractionMode.addRoof => 3,
      _ => 1,
    };
  }

  bool get _surfaceSupportsRoomAutoPick =>
      draftSession.interactionMode == RenderSceneInteractionMode.addFloor ||
      draftSession.interactionMode == RenderSceneInteractionMode.addCeiling;

}
