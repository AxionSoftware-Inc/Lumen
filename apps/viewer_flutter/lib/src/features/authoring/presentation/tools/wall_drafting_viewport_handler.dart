import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../../core/application/engine/viewer_project_session.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../../viewer/presentation/workspace/workspace_session_state.dart';
import '../../application/authoring_command_service.dart';
import '../../application/geometry/wall_authoring_geometry.dart';
import '../../application/scene_mutation_service.dart';
import '../authoring_workspace_bridge.dart';
import 'wall_tool_controller.dart';

/// Coordinates straight, rectangle, and curved-arc wall drafting & commit.
class WallDraftingViewportHandler {
  WallDraftingViewportHandler({
    required this.bridge,
    required this.hub,
  });

  final AuthoringWorkspaceBridge bridge;
  final AuthoringCoordinatorHub hub;

  ViewerWorkspaceUiController get uiController => bridge.uiController;
  WorkspaceSessionState get sessionState => bridge.sessionState;
  WallToolController get wallTool => bridge.wallTool;
  RenderSceneViewportController get viewportController =>
      bridge.viewportController;
  AuthoringCommandService get authoringCommands => bridge.authoringCommands;
  double get defaultWallThicknessMeters => bridge.defaultWallThicknessMeters;
  bool Function() get isMounted => bridge.isMounted;
  bool isEngineBacked() => bridge.isEngineBacked;
  ViewerEngineSession? getEngineRepository() => bridge.engineRepository;
  RenderSceneLevel? activeLevel(RenderScene scene) => bridge.activeLevel(scene);
  double activeLevelElevation(RenderScene scene) =>
      bridge.activeLevelElevation(scene);
  double activeLevelDefaultWallHeight(RenderScene scene) =>
      bridge.activeLevelDefaultWallHeight(scene);
  RenderSceneLevel? nextHigherLevel(RenderScene scene, int baseLevelId) =>
      bridge.nextHigherLevel(scene, baseLevelId);
  RenderScenePoint wallDraftPoint({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
  }) =>
      hub.surfaceEditing.wallDraftPoint(
        rawPoint: rawPoint,
        referenceStart: referenceStart,
      );
  void traceAndroidMutation(String message) =>
      bridge.traceAndroidMutation(message);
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

  // Wall gestures can arrive before the previous engine mutation has
  // finished. Keep the commits ordered instead of dropping the next segment.
  Future<void> _wallCommitTail = Future<void>.value();

  Future<void> handleAddWallTap(RenderScenePoint? modelPoint) async {
    if (modelPoint == null) {
      notifyState(() {
        uiController.editStatusMessage =
            'Tap the 2D plan to place wall endpoints.';
      });
      return;
    }

    final snappedPoint = wallDraftPoint(
      rawPoint: modelPoint,
      referenceStart: wallTool.drawMode == WallDrawMode.arc
          ? (wallTool.arcEnd ?? wallTool.arcStart)
          : wallTool.start,
    );

    if (wallTool.drawMode == WallDrawMode.arc) {
      await _handleAddWallArcTap(snappedPoint);
      return;
    }

    if (!wallTool.hasStart) {
      wallTool.begin(snappedPoint);
      notifyState(() {
        uiController.editStatusMessage = wallTool.drawMode ==
                WallDrawMode.rectangle
            ? 'First rectangle corner set. Tap the opposite corner.'
            : 'Wall start set. Tap again for the end point. Ortho/snap is active.';
      });
      viewportController.setWallDraft(snappedPoint, snappedPoint);
      return;
    }

    wallTool.preview(snappedPoint);
    if (wallTool.drawMode == WallDrawMode.rectangle) {
      notifyState(() {
        uiController.editStatusMessage =
            'Rectangle ready. Creating four wall segments...';
      });
      viewportController.setWallDraft(wallTool.start, snappedPoint);
      await commitWallRectangle();
      return;
    }
    notifyState(() {
      uiController.editStatusMessage =
          'Wall segment: ${sessionState.units.formatLength(wallTool.start!.distanceTo(snappedPoint))}. Creating...';
    });
    viewportController.setWallDraft(wallTool.start, snappedPoint);
    await commitWallDraft(autoContinue: true);
  }

  Future<void> _handleAddWallArcTap(RenderScenePoint point) async {
    if (!wallTool.hasArcFirstPoint) {
      wallTool.beginArcFirst(point);
      syncWallArcDraft();
      notifyState(() {
        uiController.editStatusMessage =
            'First point set. Tap the second point of the curved wall.';
      });
      return;
    }
    if (!wallTool.hasArcSecondPoint) {
      wallTool.setArcSecond(point);
      syncWallArcDraft();
      notifyState(() {
        uiController.editStatusMessage =
            'Second point set. Midpoint handle is ready; drag it to set the radius.';
      });
      return;
    }

    wallTool.beginArcControlAdjustment(point);
    syncWallArcDraft();
    await commitWallArc();
  }

  void syncWallArcDraft() {
    final start = wallTool.arcStart;
    if (start == null) {
      viewportController.setWallArcDraft(null);
      return;
    }
    final end = wallTool.arcEnd;
    final control = wallTool.arcControl;
    final geometry = end == null || control == null
        ? null
        : WallAuthoringGeometry.arcFromThreePoints(
            first: start,
            second: end,
            bend: control,
          );
    viewportController.setWallArcDraft(
      RenderSceneWallArcDraft(
        start: start,
        end: end,
        control: control,
        center: geometry?.center,
        points: geometry?.points ??
            <RenderScenePoint>[
              start,
              if (end != null) end,
              if (control != null) control,
            ],
      ),
    );
  }

  Future<void> commitWallDraft({required bool autoContinue}) async {
    final start = wallTool.start;
    final end = wallTool.end;
    if (start == null || end == null) return;

    if (autoContinue) {
      wallTool.continueFrom(end);
      if (isMounted()) {
        notifyState(() {
          uiController.editStatusMessage =
              'Wall draft ready. Continue from the last endpoint.';
        });
      }
      viewportController.setWallDraft(end, end);
    }

    final queued = _wallCommitTail.then<void>((_) async {
      try {
        await commitWallSegment(start, end);
      } catch (error) {
        if (isMounted()) {
          notifyState(() {
            uiController.editStatusMessage = 'Wall mutation failed: $error';
          });
        }
      }
    });
    _wallCommitTail = queued;
    await queued;
  }

  Future<void> commitWallRectangle() async {
    final start = wallTool.start;
    final end = wallTool.end;
    if (start == null || end == null) return;

    final corners = WallAuthoringGeometry.rectangleCorners(start, end);
    if (corners == null) {
      notifyState(() {
        uiController.editStatusMessage =
            'Rectangle needs two corners with area.';
      });
      return;
    }

    final wallTypeId = wallTool.wallTypeId;
    wallTool.clearDraft();
    viewportController.clearDraft();
    final queued = _wallCommitTail.then<void>((_) async {
      for (var index = 0; index < corners.length; index++) {
        final nextIndex = (index + 1) % corners.length;
        try {
          await commitWallSegment(
            corners[index],
            corners[nextIndex],
            wallTypeId: wallTypeId,
          );
        } catch (error) {
          if (isMounted()) {
            notifyState(() {
              uiController.editStatusMessage =
                  'Rectangle wall mutation failed: $error';
            });
          }
          break;
        }
      }
    });
    _wallCommitTail = queued;
    await queued;
    if (isMounted()) {
      notifyState(() {
        uiController.editStatusMessage = 'Rectangle walls created.';
      });
    }
  }

  Future<void> commitWallArc() async {
    final start = wallTool.arcStart;
    final end = wallTool.arcEnd;
    final control = wallTool.arcControl;
    if (start == null || end == null || control == null) return;

    final geometry = WallAuthoringGeometry.arcFromThreePoints(
      first: start,
      second: end,
      bend: control,
    );
    if (geometry == null) {
      notifyState(() {
        uiController.editStatusMessage =
            'Arc needs a radius of at least 0.25 m and a visible bend.';
      });
      return;
    }

    final scene = sessionState.scene;
    if (scene == null) return;
    final activeLevelId = activeLevel(scene)?.levelId;
    if (activeLevelId == null) {
      notifyState(() {
        uiController.editStatusMessage =
            'Select a Base Level before drawing a wall.';
      });
      return;
    }
    final topLevel = nextHigherLevel(scene, activeLevelId);
    final wallTypeId = wallTool.wallTypeId;
    wallTool.clearDraft(preserveChainEndpoint: true);
    viewportController.clearDraft();
    final queued = _wallCommitTail.then<void>((_) async {
      try {
        final mutation = SceneMutationService(
          wallAuthoringGateway: isEngineBacked() ? getEngineRepository() : null,
        );
        final outcome = await mutation.createCurvedWall(
          CreateCurvedWallRequest(
            scene: scene,
            geometry: geometry,
            baseLevelId: activeLevelId,
            topLevelId: topLevel?.levelId ?? 0,
            heightMeters: activeLevelDefaultWallHeight(scene),
            thicknessMeters: defaultWallThicknessMeters,
          ),
        );
        await _finalizeWallCreationOutcome(
          outcome: outcome,
          selectedWallTypeId: wallTypeId,
          fallbackError: 'Curved wall could not be created.',
          typeError: 'Curved wall type could not be applied.',
          successMessage: topLevel == null
              ? 'One curved wall created.'
              : 'One curved wall created and constrained to ${topLevel.name}.',
          throwOnError: true,
        );
      } catch (error) {
        if (isMounted()) {
          notifyState(() {
            uiController.editStatusMessage =
                'Curved wall mutation failed: $error';
          });
        }
      }
    });
    _wallCommitTail = queued;
    await queued;
    if (isMounted()) {
      wallTool.continueFrom(end);
      if (wallTool.drawMode == WallDrawMode.arc) {
        syncWallArcDraft();
      } else {
        viewportController.setWallDraft(end, end);
      }
      notifyState(() {
        uiController.editStatusMessage =
            'One smooth curved wall created. Tap Straight to continue.';
      });
    }
  }

  Future<void> commitWallSegment(
    RenderScenePoint start,
    RenderScenePoint end, {
    int? wallTypeId,
  }) async {
    final scene = sessionState.scene;
    if (scene == null) return;

    if (start.distanceTo(end) < 0.1) {
      if (isMounted()) {
        notifyState(() {
          uiController.editStatusMessage = 'Wall is too short.';
        });
      }
      return;
    }

    final activeLevelId = activeLevel(scene)?.levelId;
    final baseElevation = activeLevelElevation(scene);
    final wallHeight = activeLevelDefaultWallHeight(scene);
    final topLevel =
        activeLevelId == null ? null : nextHigherLevel(scene, activeLevelId);
    traceAndroidMutation(
      'wall commit: start=${start.x.toStringAsFixed(2)},${start.y.toStringAsFixed(2)} '
      'end=${end.x.toStringAsFixed(2)},${end.y.toStringAsFixed(2)} '
      'base=$activeLevelId top=${topLevel?.levelId} sceneWalls=${scene.kindCounts['wall'] ?? 0}',
    );
    if (activeLevelId == null) {
      if (isMounted()) {
        notifyState(() {
          uiController.editStatusMessage =
              'Select a Base Level before drawing a wall.';
        });
      }
      return;
    }
    final mutation = SceneMutationService(
      wallAuthoringGateway: isEngineBacked() ? getEngineRepository() : null,
    );
    final outcome = await mutation.createWall(
      CreateWallRequest(
        scene: scene,
        start: RenderScenePoint(x: start.x, y: start.y, z: baseElevation),
        end: RenderScenePoint(x: end.x, y: end.y, z: baseElevation),
        baseLevelId: activeLevelId,
        topLevelId: topLevel?.levelId ?? 0,
        heightMeters: wallHeight,
        thicknessMeters: defaultWallThicknessMeters,
      ),
    );
    await _finalizeWallCreationOutcome(
      outcome: outcome,
      selectedWallTypeId: wallTypeId ?? wallTool.wallTypeId,
      fallbackError: 'Wall could not be created.',
      typeError: 'Wall type could not be applied.',
      successMessage: topLevel == null
          ? 'Wall created with the active level height.'
          : 'Wall created and constrained to ${topLevel.name}.',
      throwOnError: false,
    );
  }

  Future<void> _finalizeWallCreationOutcome({
    required SceneMutationOutcome outcome,
    required int selectedWallTypeId,
    required String fallbackError,
    required String typeError,
    required String successMessage,
    required bool throwOnError,
  }) async {
    for (final entry in outcome.trace) {
      traceAndroidMutation(entry);
    }
    var current = outcome;
    if (!current.success || current.scene == null) {
      final msg = current.error ?? fallbackError;
      if (throwOnError) throw StateError(msg);
      if (isMounted()) {
        notifyState(() => uiController.editStatusMessage = msg);
      }
      return;
    }
    if (selectedWallTypeId != 0 && current.createdElementId != null) {
      final createdObj = current.scene!.objectById(current.createdElementId!);
      final existingTypeId = int.tryParse(
        createdObj?.metadata['wall_type_id']?.toString() ?? '',
      );
      if (existingTypeId != selectedWallTypeId) {
        final typedScene = await authoringCommands.setWallType(
          wallId: current.createdElementId!,
          wallTypeId: selectedWallTypeId,
        );
        current = SceneMutationOutcome(
          scene: typedScene.scene,
          createdElementId: current.createdElementId,
          success: typedScene.scene != null,
          trace: <String>[
            ...current.trace,
            'wall type applied=$selectedWallTypeId',
          ],
          error: typedScene.errors.isEmpty ? null : typedScene.errors.join(' '),
        );
        if (!current.success || current.scene == null) {
          final msg = current.error ?? typeError;
          if (throwOnError) throw StateError(msg);
          if (isMounted()) {
            notifyState(() => uiController.editStatusMessage = msg);
          }
          return;
        }
      }
    }
    await applySceneChange(
      current.scene!,
      message: successMessage,
      authoritative: true,
    );
    if (current.createdElementId != null) {
      await viewportController
          .selectElement(current.createdElementId.toString());
      await viewportController
          .highlightElement(current.createdElementId.toString());
    }
  }
}
