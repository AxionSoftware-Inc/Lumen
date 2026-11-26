import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../viewer/domain/view/view_configuration.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_planar.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_projection.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../application/scene/render_scene_editor.dart';
import '../../application/unified_scene_mutation_coordinator.dart';
import '../viewer_draft_session_controller.dart';
import 'level_tool_controller.dart';
import 'wall_tool_controller.dart';

/// Coordinates level drafting and start-of-move gestures for walls, elements,
/// and levels.
class ViewportMoveStartHandlers {
  const ViewportMoveStartHandlers({
    required this.uiController,
    required this.draftSession,
    required this.levelTool,
    required this.viewportController,
    required this.mutationCoordinator,
    required this.getScene,
    required this.getProjectionMode,
    required this.getUnits,
    required this.selectedObject,
    required this.activeLevel,
    required this.activeLevelDefaultWallHeight,
    required this.pickLevelAtElevation,
    required this.draftLinePoint,
    required this.setProjectionMode,
    required this.selectObject,
    required this.draftCanConfirm,
    required this.confirmDraft,
    required this.clearDraft,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final ViewerDraftSessionController draftSession;
  final LevelToolController levelTool;
  final RenderSceneViewportController viewportController;
  final UnifiedSceneMutationCoordinator mutationCoordinator;
  final RenderScene? Function() getScene;
  final RenderSceneProjectionMode Function() getProjectionMode;
  final ProjectUnitSettings Function() getUnits;
  final RenderSceneObject? Function(RenderScene scene) selectedObject;
  final RenderSceneLevel? Function(RenderScene scene) activeLevel;
  final double Function(RenderScene scene) activeLevelDefaultWallHeight;
  final RenderSceneLevel? Function(
    RenderScene scene,
    RenderScenePoint? modelPoint,
  ) pickLevelAtElevation;
  final RenderScenePoint Function({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
  }) draftLinePoint;
  final Future<void> Function(RenderSceneProjectionMode mode) setProjectionMode;
  final Future<void> Function(RenderSceneObject object) selectObject;
  final bool Function() draftCanConfirm;
  final Future<void> Function() confirmDraft;
  final Future<void> Function() clearDraft;
  final void Function(VoidCallback fn) notifyState;

  RenderScenePoint levelDraftPoint({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
  }) {
    final pt = draftLinePoint(
      rawPoint: rawPoint,
      referenceStart: referenceStart,
    );
    final scene = getScene();
    var z = (pt.z * 10).round() / 10.0;
    if (scene != null) {
      for (final lvl in scene.levels) {
        final expectedAbove = lvl.elevationMeters + lvl.defaultWallHeightMeters;
        if ((pt.z - expectedAbove).abs() <= 0.25) {
          z = (expectedAbove * 100).round() / 100.0;
          break;
        }
      }
    }
    if (referenceStart != null) {
      z = referenceStart.z;
    }
    return RenderScenePoint(x: pt.x, y: pt.y, z: z);
  }

  Future<void> handleAddLevelTap(RenderScenePoint? modelPoint) async {
    if (!getProjectionMode().isElevation) {
      notifyState(() {
        uiController.editStatusMessage = 'Fasad ko\'rinishiga o\'tilmoqda...';
      });
      await setProjectionMode(kDefaultElevationProjectionMode);
      return;
    }

    if (modelPoint == null) {
      notifyState(() {
        uiController.editStatusMessage =
            'Tap the elevation view to place a level line.';
      });
      return;
    }

    final snappedPoint = levelDraftPoint(
      rawPoint: modelPoint,
      referenceStart: levelTool.start,
    );

    if (!levelTool.hasDraft) {
      levelTool.begin(snappedPoint);
      notifyState(() {
        uiController.editStatusMessage =
            'Level elevation set at ${getUnits().formatLength(snappedPoint.z)}. Tap again to define line length.';
      });
      viewportController.setWallDraft(snappedPoint, snappedPoint);
      return;
    }

    levelTool.preview(snappedPoint);
    notifyState(() {
      uiController.editStatusMessage =
          'Level line ready at ${getUnits().formatLength(levelTool.start!.z)}. Creating level...';
    });
    viewportController.setWallDraft(levelTool.start, snappedPoint);
    await commitLevelDraft();
  }

  Future<void> commitLevelDraft() async {
    final scene = getScene();
    final start = levelTool.start;
    final end = levelTool.end;
    if (scene == null || start == null || end == null) return;

    final elevation = start.z;
    await mutationCoordinator.execute(
      scene: scene,
      message: 'Level created at ${getUnits().formatLength(elevation)}.',
      engineAction: (commands) => commands.createLevel(
        name: 'Level ${scene.levels.length + 1}',
        elevationMeters: elevation,
        defaultWallHeightMeters: activeLevelDefaultWallHeight(scene),
      ),
      fallbackAction: (current) => RenderSceneEditor.createLevel(
        scene: current,
        name: 'Level ${current.levels.length + 1}',
        elevationMeters: elevation,
        defaultWallHeightMeters: activeLevelDefaultWallHeight(current),
      ),
    );
    await clearDraft();
  }

  Future<void> handleMoveWallTap(
    RenderScene scene,
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) async {
    final selected = selectedObject(scene);
    RenderSceneObject? wall;

    final p0 = viewportController.screenToModelPlan(
      Offset.zero,
      viewportController.viewportSize,
    );
    final p1 = viewportController.screenToModelPlan(
      const Offset(44.0, 0.0),
      viewportController.viewportSize,
    );
    final screenTouchToleranceMeters =
        (p0 != null && p1 != null) ? p0.distanceTo(p1) : 0.65;

    if (selected?.kindKey == 'wall' && modelPoint != null) {
      final selStart = RenderSceneEditor.wallStartPoint(selected!);
      final selEnd = RenderSceneEditor.wallEndPoint(selected);
      if (selStart != null && selEnd != null) {
        final selTolerance = math.max(0.50, screenTouchToleranceMeters);
        if (modelPoint.distanceTo(selStart) <= selTolerance ||
            modelPoint.distanceTo(selEnd) <= selTolerance) {
          wall = selected;
        }
      }
    }

    wall ??= tappedObject?.kindKey == 'wall'
        ? tappedObject
        : (selected?.kindKey == 'wall' ? selected : null);

    if (wall == null) {
      notifyState(() {
        uiController.editStatusMessage = 'Select or tap a wall to move.';
      });
      return;
    }

    if (draftSession.moveAnchorPoint == null) {
      final start = RenderSceneEditor.wallStartPoint(wall);
      final end = RenderSceneEditor.wallEndPoint(wall);
      final anchor = modelPoint ?? RenderSceneEditor.wallCenterPoint(wall);
      if (start == null || end == null || anchor == null) return;

      final arcGeometry = RenderSceneEditor.wallArcGeometry(wall);
      final midpoint = arcGeometry == null
          ? RenderSceneEditor.wallMidpointPoint(wall)
          : arcGeometry.points[arcGeometry.points.length ~/ 2];
      final startDistance = anchor.distanceTo(start);
      final endDistance = anchor.distanceTo(end);
      final midpointDistance = midpoint?.distanceTo(anchor) ?? double.infinity;
      var moveMode = WallMoveMode.translate;
      final wallLength = start.distanceTo(end);

      final handleTolerance = math.max(0.50, screenTouchToleranceMeters);
      final isShortWall = wallLength <= handleTolerance * 1.6;

      if (midpoint != null &&
          midpointDistance <= handleTolerance * 0.8 &&
          midpointDistance <= startDistance &&
          midpointDistance <= endDistance) {
        moveMode = WallMoveMode.arcControl;
      } else if (startDistance <= endDistance &&
          (startDistance <= handleTolerance || isShortWall)) {
        moveMode = WallMoveMode.startHandle;
      } else if (endDistance < startDistance &&
          (endDistance <= handleTolerance || isShortWall)) {
        moveMode = WallMoveMode.endHandle;
      }
      notifyState(() {
        draftSession.draftMoveTarget = wall;
        draftSession.moveAnchorPoint = moveMode == WallMoveMode.translate
            ? anchor
            : moveMode == WallMoveMode.arcControl
                ? midpoint
                : (moveMode == WallMoveMode.startHandle ? start : end);
        draftSession.moveWallOriginalStart = start;
        draftSession.moveWallOriginalEnd = end;
        draftSession.wallMoveMode = moveMode;
        draftSession.draftWallArcGeometry = arcGeometry;
        draftSession.draftWallStart = arcGeometry == null ? start : null;
        draftSession.draftWallEnd = arcGeometry == null ? end : null;
        uiController.editStatusMessage = moveMode == WallMoveMode.translate
            ? 'Wall move preview started. Drag the wall.'
            : moveMode == WallMoveMode.arcControl
                ? 'Arc radius preview started. Drag the midpoint handle.'
                : 'Wall endpoint preview started. Drag the endpoint.';
      });
      if (arcGeometry != null && midpoint != null) {
        viewportController.setWallArcDraft(
          RenderSceneWallArcDraft(
            start: arcGeometry.start,
            end: arcGeometry.end,
            control: midpoint,
            center: arcGeometry.center,
            points: arcGeometry.points,
          ),
        );
      } else {
        viewportController.setWallDraft(start, end);
      }
      return;
    }

    if (draftCanConfirm()) {
      await confirmDraft();
    }
  }

  void handleMoveElementStart(
    RenderScene scene,
    RenderSceneObject element,
    RenderScenePoint? modelPoint,
  ) {
    final elementId = element.elementId;
    final anchor = modelPoint ?? element.bounds.center;
    if (elementId == null) return;
    unawaited(selectObject(element));
    notifyState(() {
      draftSession.draftMoveTarget = element;
      draftSession.moveAnchorPoint = anchor;
      draftSession.draftMoveElementPoint = anchor;
      uiController.editStatusMessage =
          'Drag the selected ${prettySceneKind(element.kind)} and release to place it.';
    });
    viewportController.setObjectMoveDraft(
      RenderSceneObjectMoveDraft(
        object: element,
        delta: RenderScenePoint.zero(),
      ),
    );
  }

  void handleMoveLevelStart(
    RenderScene scene,
    RenderScenePoint? modelPoint, {
    RenderSceneLevel? pickedLevel,
  }) {
    if (!getProjectionMode().isElevation) {
      notifyState(() {
        uiController.editStatusMessage =
            'Move level works only in an elevation view.';
      });
      return;
    }
    final level = pickedLevel ??
        pickLevelAtElevation(scene, modelPoint) ??
        activeLevel(scene);
    if (level == null || modelPoint == null) return;
    if (pickedLevel == null &&
        (modelPoint.z - level.elevationMeters).abs() > 0.8) {
      notifyState(() {
        uiController.editStatusMessage =
            'Level line yaqinidan ushlab suring. Active level: ${level.name}.';
      });
      return;
    }
    final preview = levelDraftEndpointsForElevation(scene, level.elevationMeters);
    notifyState(() {
      draftSession.draftMoveLevelId = level.levelId;
      draftSession.moveLevelOriginalElevation = level.elevationMeters;
      draftSession.moveAnchorPoint = modelPoint;
      draftSession.draftWallStart = preview.$1;
      draftSession.draftWallEnd = preview.$2;
      uiController.editStatusMessage =
          '${level.name} move preview started (${getUnits().formatLength(level.elevationMeters)}).';
    });
    viewportController.setWallDraft(preview.$1, preview.$2);
  }

  (RenderScenePoint, RenderScenePoint) levelDraftEndpointsForElevation(
    RenderScene scene,
    double elevation,
  ) {
    final bounds = scene.bounds;
    final descriptor = getProjectionMode().planarDescriptor;
    if (descriptor == null || !descriptor.isElevation) {
      return (
        RenderScenePoint(
            x: bounds.min.x - 1.0, y: bounds.center.y, z: elevation),
        RenderScenePoint(
            x: bounds.max.x + 1.0, y: bounds.center.y, z: elevation),
      );
    }
    final horizontalMin =
        descriptor.minAxis(bounds, descriptor.horizontalAxis) - 1.0;
    final horizontalMax =
        descriptor.maxAxis(bounds, descriptor.horizontalAxis) + 1.0;
    return (
      descriptor.pointOnPlane(
        bounds: bounds,
        horizontalValue: horizontalMin,
        verticalValue: elevation,
      ),
      descriptor.pointOnPlane(
        bounds: bounds,
        horizontalValue: horizontalMax,
        verticalValue: elevation,
      ),
    );
  }
}
