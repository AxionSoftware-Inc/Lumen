import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/application/engine/viewer_project_session.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../../viewer/presentation/workspace/workspace_session_state.dart';
import '../../application/authoring_command_service.dart';
import '../../application/geometry/opening_authoring_geometry.dart';
import '../../application/scene/render_scene_editor.dart';
import '../viewer_draft_session_controller.dart';
import 'opening_tool_controller.dart';

/// Handles door, window, and wall-opening preview, validation, and commit flows.
class OpeningAuthoringViewportHandler {
  const OpeningAuthoringViewportHandler({
    required this.uiController,
    required this.sessionState,
    required this.draftSession,
    required this.openingTool,
    required this.viewportController,
    required this.authoringCommands,
    required this.isMounted,
    required this.isEngineBacked,
    required this.getEngineRepository,
    required this.selectedObject,
    required this.applyEngineSceneResult,
    required this.applySceneChange,
    required this.clearDraft,
    required this.setInteractionMode,
    required this.setProjectionMode,
    required this.selectLevel,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final WorkspaceSessionState sessionState;
  final ViewerDraftSessionController draftSession;
  final OpeningToolController openingTool;
  final RenderSceneViewportController viewportController;
  final AuthoringCommandService authoringCommands;
  final bool Function() isMounted;
  final bool Function() isEngineBacked;
  final ViewerEngineSession? Function() getEngineRepository;
  final RenderSceneObject? Function(RenderScene? scene) selectedObject;
  final Future<void> Function(
    RenderSceneLoadResult result, {
    required String message,
  }) applyEngineSceneResult;
  final Future<void> Function(RenderScene scene, {required String message})
      applySceneChange;
  final Future<void> Function() clearDraft;
  final Future<void> Function(RenderSceneInteractionMode mode)
      setInteractionMode;
  final Future<void> Function(RenderSceneProjectionMode mode) setProjectionMode;
  final Future<void> Function(RenderSceneLevel level) selectLevel;
  final void Function(VoidCallback fn) notifyState;

  RenderSceneObject? resolveHostWall(
    RenderScene scene,
    RenderSceneObject? tappedObject,
  ) {
    if (tappedObject != null && tappedObject.kindKey == 'wall') {
      return tappedObject;
    }

    final selected = selectedObject(scene);
    if (selected != null && selected.kindKey == 'wall') {
      return selected;
    }

    return openingTool.hostWall;
  }

  Future<void> commitOpeningDraft(
    RenderScene scene,
    RenderSceneObject hostWall,
  ) async {
    if (RenderSceneQueries.isGlassWall(scene, hostWall)) {
      notifyState(() {
        uiController.editStatusMessage =
            RenderSceneQueries.glassWallOpeningMessage;
      });
      viewportController.setOpeningDraft(null);
      return;
    }

    final openingDraft = viewportController.draftOpening;
    if (openingDraft != null && !openingDraft.valid) {
      notifyState(() {
        uiController.editStatusMessage = openingDraft.message;
      });
      return;
    }

    final offset = openingTool.offsetMeters;
    final repository = getEngineRepository();
    final isWallOpening =
        draftSession.interactionMode == RenderSceneInteractionMode.addWallOpening;
    final isDoor =
        draftSession.interactionMode == RenderSceneInteractionMode.addDoor;
    final kindName =
        isWallOpening ? 'Wall opening' : (isDoor ? 'Door' : 'Window');

    if (isEngineBacked() && repository != null && hostWall.elementId != null) {
      try {
        final result = isWallOpening
            ? (openingTool.sillHeightMeters > 0
                ? await authoringCommands.createWindow(
                    name: 'Wall Opening',
                    hostWallId: hostWall.elementId!,
                    offsetMeters: offset,
                    widthMeters: openingTool.widthMeters,
                    heightMeters: openingTool.heightMeters,
                    sillHeightMeters: openingTool.sillHeightMeters,
                  )
                : await authoringCommands.createDoor(
                    name: 'Wall Opening',
                    hostWallId: hostWall.elementId!,
                    offsetMeters: offset,
                    widthMeters: openingTool.widthMeters,
                    heightMeters: openingTool.heightMeters,
                  ))
            : (isDoor
                ? await authoringCommands.createDoor(
                    name: 'Door',
                    hostWallId: hostWall.elementId!,
                    offsetMeters: offset,
                    widthMeters: openingTool.widthMeters,
                    heightMeters: openingTool.heightMeters,
                  )
                : await authoringCommands.createWindow(
                    name: 'Window',
                    hostWallId: hostWall.elementId!,
                    offsetMeters: offset,
                    widthMeters: openingTool.widthMeters,
                    heightMeters: openingTool.heightMeters,
                    sillHeightMeters: openingTool.sillHeightMeters,
                  ));
        await applyEngineSceneResult(
          result,
          message: '$kindName created.',
        );
        await clearDraft();
      } catch (error) {
        if (isMounted()) {
          notifyState(() {
            uiController.editStatusMessage =
                '$kindName could not be created: $error';
          });
        }
      }
      return;
    }

    if (isMounted()) {
      notifyState(() {
        uiController.editStatusMessage =
            '$kindName creation requires the C++ native engine.';
      });
    }
  }

  void syncOpeningDraft() {
    final hostWall = openingTool.hostWall;
    if (hostWall == null) {
      viewportController.setOpeningDraft(null);
      return;
    }

    final offset = openingTool.offsetMeters;
    final isWallOpening =
        draftSession.interactionMode == RenderSceneInteractionMode.addWallOpening;
    final kind = isWallOpening
        ? 'Wall Opening'
        : (draftSession.interactionMode == RenderSceneInteractionMode.addDoor ||
                (draftSession.interactionMode ==
                        RenderSceneInteractionMode.moveOpening &&
                    draftSession.draftMoveTarget?.kindKey == 'door')
            ? 'Door'
            : 'Window');
    final sillHeight = (kind == 'Window' || isWallOpening)
        ? openingTool.sillHeightMeters
        : 0.0;
    final valid = OpeningAuthoringGeometry.isValid(
      hostWall: hostWall,
      offsetMeters: offset,
      widthMeters: openingTool.widthMeters,
      heightMeters: openingTool.heightMeters,
      sillHeightMeters: sillHeight,
    );
    final validationMessage = OpeningAuthoringGeometry.validationMessage(
      hostWall: hostWall,
      offsetMeters: offset,
      widthMeters: openingTool.widthMeters,
      heightMeters: openingTool.heightMeters,
      sillHeightMeters: sillHeight,
    );

    viewportController.setOpeningDraft(
      RenderSceneOpeningDraft(
        kind: kind,
        hostWallId: hostWall.elementId,
        offsetMeters: offset,
        widthMeters: openingTool.widthMeters,
        heightMeters: openingTool.heightMeters,
        sillHeightMeters: sillHeight,
        valid: valid,
        message: valid
            ? 'Ready to create $kind.'
            : (validationMessage ?? 'Adjust the opening dimensions.'),
      ),
    );
  }

  /// Activates opening drawing mode on a selected host wall.
  Future<void> startWallOpeningAuthoring(RenderSceneObject hostWall) async {
    final scene = sessionState.scene;
    if (scene != null && RenderSceneQueries.isGlassWall(scene, hostWall)) {
      notifyState(() {
        uiController.editStatusMessage =
            RenderSceneQueries.glassWallOpeningMessage;
      });
      return;
    }

    if (sessionState.projectionMode != RenderSceneProjectionMode.topDown) {
      await setProjectionMode(RenderSceneProjectionMode.topDown);
    }

    if (hostWall.levelId != null && scene != null) {
      final lvl = scene.levelById(hostWall.levelId!);
      if (lvl != null) {
        await selectLevel(lvl);
      }
    }

    final wallLength = RenderSceneQueries.wallLength(hostWall) ?? 3.0;
    final wallHeight = RenderSceneQueries.wallHeight(hostWall) ?? 2.7;
    final initialWidth = math.min(1.2, math.max(0.6, wallLength * 0.4));
    final initialHeight = math.min(2.1, wallHeight);
    final initialOffset = wallLength * 0.5;

    openingTool.setWidth(initialWidth);
    openingTool.setHeight(initialHeight);
    openingTool.setSillHeight(0.0);
    openingTool.setOffset(initialOffset);
    openingTool.setHostWall(hostWall);

    await setInteractionMode(RenderSceneInteractionMode.addWallOpening);

    notifyState(() {
      openingTool.setHostWall(hostWall);
      openingTool.setWidth(initialWidth);
      openingTool.setHeight(initialHeight);
      openingTool.setSillHeight(0.0);
      openingTool.setOffset(initialOffset);
      uiController.editStatusMessage =
          'Devorda o‘yiq uzunligini chizing yoki sozlang va Yakunlash (Finish) tugmasini bosing.';
      uiController.statusMessage = uiController.editStatusMessage;
    });

    syncOpeningDraft();
  }
}
