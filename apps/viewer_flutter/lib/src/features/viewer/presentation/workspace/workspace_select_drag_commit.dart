import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../authoring/application/geometry/datum_guide_editor.dart';
import '../../../elements/application/parameters/stair_element_parameters.dart';
import '../../../mep/application/mep_network_geometry.dart';
import '../viewport/render_scene_viewport_planar.dart';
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

    if (draftSession.draftDatumGuide != null &&
        draftSession.draftDatumStart != null &&
        draftSession.draftDatumEnd != null) {
      final guide = draftSession.draftDatumGuide!;
      final handle = draftSession.draftDatumHandle;
      final start = draftSession.draftDatumStart!;
      final end = draftSession.draftDatumEnd!;
      if (guide.kind == DatumGuideKind.level &&
          handle == DatumGuideHandle.body &&
          guide.level != null) {
        final elevation = end.z;
        await mutationCoordinator.execute(
          scene: sessionState.scene,
          message:
              'Level elevation updated to ${sessionState.units.formatLength(elevation)}.',
          engineAction: (commands) => commands.moveLevelElevation(
            levelId: guide.level!.levelId,
            elevationMeters: elevation,
          ),
        );
      } else if (sessionState.scene != null) {
        final axis =
            sessionState.projectionMode.planarDescriptor?.horizontalAxis ==
                    RenderSceneAxis.y
                ? DatumHorizontalAxis.y
                : DatumHorizontalAxis.x;
        final nextScene = DatumGuideEditor.applyDatumGuideUpdate(
          scene: sessionState.scene!,
          guide: guide,
          start: start,
          end: end,
          elevationHorizontalAxis: axis,
        );
        runtime.notifyState(() {
          sessionState.scene = nextScene;
          sessionState.projectHasChanges = true;
          runtime.uiController.statusMessage = '${guide.label} yangilandi.';
          runtime.uiController.editStatusMessage = null;
        });
        await runtime.viewportController.updateRenderScene(
          bundle.viewStateCoordinator.policy.sceneForViewport(nextScene),
        );
      }
      await clearDraft();
      return;
    }

    if (draftSession.draftStairEditTarget?.elementId != null &&
        draftSession.draftStairPathPoints != null &&
        draftSession.draftStairPathPoints!.length >= 2) {
      final stair = draftSession.draftStairEditTarget!;
      final pts = draftSession.draftStairPathPoints!;
      final params = StairElementParameters.fromObject(stair);
      final nextLayoutKind = pts.length == 2
          ? 0
          : (pts.length == 3 && params.layoutKind == 1)
              ? 1
              : (pts.length == 4 && params.layoutKind == 2)
                  ? 2
                  : 3;
      await mutationCoordinator.execute(
        scene: sessionState.scene,
        message: "Zina yo'li yangilandi.",
        engineAction: (commands) => commands.updateStairLayout(
          stairId: stair.elementId!,
          pathPoints: pts,
          widthMeters: params.widthMeters ?? 1.2,
          landingDepthMeters: params.landingDepthMeters,
          layoutKind: nextLayoutKind,
          railingEnabled: params.railingEnabled,
        ),
      );
      runtime.viewportController.setStairDraft(null);
      await clearDraft();
      return;
    }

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

    if (draftSession.draftMoveTarget != null &&
        MepNetworkGeometry.isMepCurve(draftSession.draftMoveTarget!) &&
        draftSession.draftMoveTarget?.elementId != null &&
        draftSession.moveAnchorPoint != null &&
        draftSession.draftMoveElementPoint != null &&
        sessionState.scene != null) {
      final target = draftSession.draftMoveTarget!;
      if (MepNetworkGeometry.isContextReadOnly(target)) {
        runtime.notifyState(() {
          runtime.uiController.editStatusMessage =
              "Bog'langan arxitektura/MEP foni (Linked) tahrirlanmaydi.";
        });
        await clearDraft();
        return;
      }
      final delta =
          draftSession.draftMoveElementPoint! - draftSession.moveAnchorPoint!;
      if (delta.x.abs() > 1e-6 ||
          delta.y.abs() > 1e-6 ||
          delta.z.abs() > 1e-6) {
        final result = MepNetworkGeometry.applyMepMove(
          scene: sessionState.scene!,
          target: target,
          delta: delta,
        );
        runtime.notifyState(() {
          sessionState.scene = result.scene;
          sessionState.projectHasChanges = true;
          runtime.uiController.statusMessage =
              '${prettySceneKind(target.kind)} siljitildi '
              '(${result.plan.translatedFittingIds.length} ta tirsak, '
              '${result.plan.stretchedNeighborCount} ta ulangan segment yangilandi).';
          runtime.uiController.editStatusMessage = null;
        });
        await runtime.viewportController.updateRenderScene(
          bundle.viewStateCoordinator.policy.sceneForViewport(result.scene),
        );
      }
      await clearDraft();
      return;
    }

    if ((draftSession.draftMoveTarget?.isFamilyInstance == true ||
            draftSession.draftMoveTarget?.kindKey == 'stair') &&
        draftSession.draftMoveTarget?.elementId != null &&
        draftSession.moveAnchorPoint != null &&
        draftSession.draftMoveElementPoint != null) {
      final target = draftSession.draftMoveTarget!;
      if (target.metadata['is_context_underlay']?.toString().toLowerCase() == 'true' ||
          target.metadata['read_only']?.toString().toLowerCase() == 'true') {
        runtime.notifyState(() {
          runtime.uiController.editStatusMessage =
              "Bog'langan arxitektura foni (Linked) tahrirlanmaydi.";
        });
        await clearDraft();
        return;
      }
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
