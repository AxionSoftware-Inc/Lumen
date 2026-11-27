import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/application/engine/viewer_project_session.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../elements/application/opening_element_parameters.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../../viewer/presentation/workspace/workspace_session_state.dart';
import '../../application/authoring_command_service.dart';
import '../../application/geometry/opening_authoring_geometry.dart';
import '../../application/geometry/plan_sketch_geometry.dart';
import '../../application/scene/render_scene_editor.dart';
import '../viewer_draft_session_controller.dart';
import 'opening_tool_controller.dart';
import 'trim_extend_tool_controller.dart';

/// Handles level-move preview, opening placement/move previews, and trim/extend
/// tap & commit workflows.
class OpeningAndTrimViewportHandler {
  const OpeningAndTrimViewportHandler({
    required this.uiController,
    required this.sessionState,
    required this.draftSession,
    required this.openingTool,
    required this.trimTool,
    required this.viewportController,
    required this.authoringCommands,
    required this.isMounted,
    required this.getSnapDraftToGrid,
    required this.isEngineBacked,
    required this.getEngineRepository,
    required this.draftCanConfirm,
    required this.levelDraftEndpointsForElevation,
    required this.selectObject,
    required this.primeOpeningDraftFromObject,
    required this.snapDouble,
    required this.selectedObject,
    required this.syncOpeningDraft,
    required this.applyEngineSceneResult,
    required this.clearDraft,
    required this.confirmDraft,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final WorkspaceSessionState sessionState;
  final ViewerDraftSessionController draftSession;
  final OpeningToolController openingTool;
  final TrimExtendToolController trimTool;
  final RenderSceneViewportController viewportController;
  final AuthoringCommandService authoringCommands;
  final bool Function() isMounted;
  final bool Function() getSnapDraftToGrid;
  final bool Function() isEngineBacked;
  final ViewerEngineSession? Function() getEngineRepository;
  final bool Function() draftCanConfirm;
  final (RenderScenePoint, RenderScenePoint) Function(
    RenderScene scene,
    double elevationMeters,
  ) levelDraftEndpointsForElevation;
  final Future<void> Function(RenderSceneObject object) selectObject;
  final void Function(RenderSceneObject object) primeOpeningDraftFromObject;
  final double Function(double value, [double step]) snapDouble;
  final RenderSceneObject? Function(RenderScene? scene) selectedObject;
  final void Function() syncOpeningDraft;
  final Future<void> Function(
    RenderSceneLoadResult result, {
    required String message,
  }) applyEngineSceneResult;
  final Future<void> Function() clearDraft;
  final Future<void> Function() confirmDraft;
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
          'Level move preview: ${sessionState.units.formatLength(nextElevation)}';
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
                (draftSession.interactionMode ==
                        RenderSceneInteractionMode.moveOpening &&
                    draftSession.draftMoveTarget?.kindKey == 'door')
            ? 'Door'
            : 'Window');
    final effectiveSill = (isWallOpening || kind == 'Window')
        ? openingTool.sillHeightMeters
        : 0.0;
    if (RenderSceneQueries.isGlassWall(scene, hostWall)) {
      if (announce) {
        notifyState(() {
          openingTool.setHostWall(hostWall);
          uiController.editStatusMessage =
              RenderSceneQueries.glassWallOpeningMessage;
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
          uiController.editStatusMessage =
              'Unable to compute wall-local offset.';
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
        uiController.editStatusMessage =
            'Tap a wall near the endpoint to trim or extend.';
      });
      return;
    }
    final start = RenderSceneQueries.wallStartPoint(tappedObject);
    final end = RenderSceneQueries.wallEndPoint(tappedObject);
    if (start == null || end == null || tappedObject.elementId == null) {
      notifyState(() {
        uiController.editStatusMessage =
            'The selected wall has no editable axis geometry.';
      });
      return;
    }
    final touchPoint =
        modelPoint ?? RenderSceneQueries.wallCenterPoint(tappedObject) ?? start;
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
}
