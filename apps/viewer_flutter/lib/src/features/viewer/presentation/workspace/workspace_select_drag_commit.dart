import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../authoring/application/scene/render_scene_editor.dart';
import '../../../authoring/application/unified_scene_mutation_coordinator.dart';
import '../../../authoring/presentation/tools/opening_tool_controller.dart';
import '../../../authoring/presentation/viewer_draft_session_controller.dart';
import 'workspace_session_state.dart';

/// Commits select-mode drag moves (levels, curved/straight walls, openings,
/// and family/stair instances) when a pointer drag ends.
class WorkspaceSelectDragCommit {
  const WorkspaceSelectDragCommit._();

  static Future<void> commit({
    required WorkspaceSessionState sessionState,
    required ViewerDraftSessionController draftSession,
    required OpeningToolController openingTool,
    required UnifiedSceneMutationCoordinator mutationCoordinator,
    required Future<RenderSceneLoadResult> Function({
      required RenderSceneObject wall,
      required RenderScenePoint start,
      required RenderScenePoint end,
    }) setWallAxisKeepingJoins,
    required Future<void> Function(
      RenderScene nextScene, {
      required String message,
    }) applySceneChange,
    required Future<void> Function() clearDraft,
  }) async {
    if (draftSession.draftMoveLevelId != null &&
        draftSession.draftWallEnd != null) {
      final levelId = draftSession.draftMoveLevelId!;
      final elevation = draftSession.draftWallEnd!.z;
      await mutationCoordinator.execute(
        scene: sessionState.scene,
        message:
            'Level elevation updated to ${sessionState.units.formatLength(elevation)}.',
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
        scene: sessionState.scene,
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
          scene: sessionState.scene,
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
      } else if (sessionState.scene != null) {
        final nextScene = RenderSceneEditor.setWallAxis(
          scene: sessionState.scene!,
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
        scene: sessionState.scene,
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

    if ((draftSession.draftMoveTarget?.isFamilyInstance == true ||
            draftSession.draftMoveTarget?.kindKey == 'stair') &&
        draftSession.draftMoveTarget?.elementId != null &&
        draftSession.moveAnchorPoint != null &&
        draftSession.draftMoveElementPoint != null) {
      final target = draftSession.draftMoveTarget!;
      final delta =
          draftSession.draftMoveElementPoint! - draftSession.moveAnchorPoint!;
      if (delta.x.abs() > 1e-6 || delta.y.abs() > 1e-6) {
        await mutationCoordinator.execute(
          scene: sessionState.scene,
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
