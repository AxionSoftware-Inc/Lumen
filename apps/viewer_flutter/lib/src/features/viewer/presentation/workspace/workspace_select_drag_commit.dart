import '../../../../core/application/render_scene/render_scene_models.dart';
import 'workspace_coordinator_bundle.dart';
import 'workspace_runtime_context.dart';

/// Commits select-mode drag moves (levels, curved/straight walls, openings,
/// and family/stair instances) when a pointer drag ends.
class WorkspaceSelectDragCommit {
  const WorkspaceSelectDragCommit._();

  static Future<void> commit({
    required WorkspaceRuntimeContext runtime,
    required WorkspaceCoordinatorBundle bundle,
  }) async {
    final sessionState = runtime.sessionState;
    final draftSession = runtime.draftSession;
    final openingTool = runtime.openingTool;
    final mutationCoordinator = bundle.mutationCoordinator;
    final clearDraft = bundle.authoringStateCoordinator.clearDraft;
    final setWallAxisKeepingJoins =
        bundle.wallEditingHandler.setWallAxisKeepingJoins;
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
        );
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
        try {
          await mutationCoordinator.execute(
            scene: sessionState.scene,
            message: '${prettySceneKind(target.kind)} moved.',
            engineAction: (commands) => commands.moveElement(
              elementId: target.elementId!,
              deltaX: delta.x,
              deltaY: delta.y,
            ),
          );
        } catch (error) {
          runtime.notifyState(() {
            runtime.uiController.editStatusMessage =
                '${prettySceneKind(target.kind)} could not be moved: $error';
          });
        }
      }
      await clearDraft();
    }
  }
}
