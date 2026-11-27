import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/application/engine/viewer_project_session.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../../viewer/presentation/workspace/workspace_session_state.dart';
import '../../application/authoring_command_service.dart';
import '../../application/geometry/plan_sketch_geometry.dart';
import '../../application/geometry/wall_repair_geometry.dart';
import 'surface_tool_controller.dart';

/// Repairs touch-drawn wall endpoint joins before room/surface authoring.
class WallJoinRepairController {
  const WallJoinRepairController({
    required this.uiController,
    required this.sessionState,
    required this.surfaceTool,
    required this.authoringCommands,
    required this.isMounted,
    required this.isEngineBacked,
    required this.getEngineRepository,
    required this.draftCanConfirm,
    required this.applyEngineSceneResult,
    required this.syncSurfaceDraftFromWalls,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final WorkspaceSessionState sessionState;
  final SurfaceToolController surfaceTool;
  final AuthoringCommandService authoringCommands;
  final bool Function() isMounted;
  final bool Function() isEngineBacked;
  final ViewerEngineSession? Function() getEngineRepository;
  final bool Function() draftCanConfirm;
  final Future<void> Function(
    RenderSceneLoadResult result, {
    required String message,
  }) applyEngineSceneResult;
  final void Function(RenderScene scene) syncSurfaceDraftFromWalls;
  final void Function(VoidCallback fn) notifyState;

  /// Repairs the current touch-drawn wall boundary without guessing a room
  /// rectangle.
  Future<void> repairWallJoins() async {
    final repository = getEngineRepository();
    if (!isEngineBacked() ||
        repository == null ||
        sessionState.activeLevelId == null) {
      notifyState(() {
        uiController.editStatusMessage =
            'Wall repair requires the Android native engine.';
      });
      return;
    }

    final pickedIds =
        surfaceTool.drawMode == RenderSceneSurfaceDrawMode.pickWalls &&
                surfaceTool.wallIds.isNotEmpty
            ? surfaceTool.wallIds.toSet()
            : null;
    var scene = sessionState.scene;
    if (scene == null) return;
    var repairs = 0;
    var skipped = 0;
    final excludedPairs = <String>{};
    final maximumSuccessfulRepairs = pickedIds == null ? 8 : 1;
    try {
      var result = await authoringCommands.autoJoinWalls();
      await applyEngineSceneResult(
        result,
        message: 'Wall joins checked.',
      );
      scene = result.scene;

      for (var attempt = 0;
          attempt < 16 && repairs < maximumSuccessfulRepairs && scene != null;
          attempt++) {
        final candidate = WallRepairGeometry.bestCandidate(
          scene,
          wallIds: pickedIds,
          levelId: sessionState.activeLevelId,
          excludedPairs: excludedPairs,
        );
        if (candidate == null) break;
        try {
          result = await authoringCommands.trimExtendWalls(
            firstWallId: candidate.firstWallId,
            firstUsesStart: candidate.firstEndpoint == PlanSketchEndpoint.start,
            secondWallId: candidate.secondWallId,
            secondUsesStart:
                candidate.secondEndpoint == PlanSketchEndpoint.start,
          );
          repairs++;
          await applyEngineSceneResult(
            result,
            message: 'Wall gap repaired ($repairs).',
          );
          scene = result.scene;
        } catch (_) {
          excludedPairs.add(candidate.key);
          skipped++;
        }
      }

      result = await authoringCommands.detectRooms();
      await applyEngineSceneResult(
        result,
        message: repairs == 0
            ? skipped == 0
                ? 'Wall joins are ready. No unsafe gap was found.'
                : '$skipped unsafe pair(s) skipped; room boundaries updated.'
            : '$repairs ta wall gap tuzatildi'
                '${skipped == 0 ? '' : ', $skipped pair(s) skipped'}; room boundaries updated.',
      );
      scene = result.scene;
      if (surfaceTool.drawMode == RenderSceneSurfaceDrawMode.pickWalls &&
          scene != null) {
        syncSurfaceDraftFromWalls(scene);
      }
      if (!isMounted()) return;
      notifyState(() {
        uiController.editStatusMessage = draftCanConfirm()
            ? 'Contour closed. Use Finish or Auto Room.'
            : repairs == 0
                ? 'Contour is open. Tap the two closest wall endpoints or use Trim / Extend.'
                : 'Contour is open. Use Trim / Extend to close the remaining gap.';
      });
    } catch (error) {
      if (!isMounted()) return;
      notifyState(() {
        uiController.editStatusMessage = 'Wall repair failed: $error';
        uiController.statusMessage = uiController.editStatusMessage;
      });
    }
  }
}
