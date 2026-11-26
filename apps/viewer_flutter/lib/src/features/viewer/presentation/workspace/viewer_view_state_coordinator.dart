import 'package:flutter/foundation.dart';

import '../../../../core/application/engine/viewer_engine_contracts.dart';
import '../../../../core/application/engine/viewer_project_session.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../authoring/application/authoring_command_service.dart';
import '../../../authoring/application/scene/render_scene_editor.dart';
import '../../../authoring/application/unified_scene_mutation_coordinator.dart';
import '../../../elements/application/wall_element_parameters.dart';
import '../../application/scene_view_service.dart';
import '../../application/viewport/viewer_viewport_scene_policy.dart';
import '../viewport/render_scene_viewport_controller.dart';
import '../viewport/render_scene_viewport_types.dart';
import 'viewer_workspace_ui_controller.dart';

/// Coordinates viewport scene policy queries, wall level/join quick actions,
/// and active level transitions.
class ViewerViewStateCoordinator {
  const ViewerViewStateCoordinator({
    required this.uiController,
    required this.viewportController,
    required this.authoringCommands,
    required this.mutationCoordinator,
    required this.sceneViews,
    required this.defaultWallHeightMeters,
    required this.isMounted,
    required this.getScene,
    required this.setScene,
    required this.getEngineRepository,
    required this.isEngineBacked,
    required this.getActiveLevelId,
    required this.setActiveLevelIdState,
    required this.getActiveSectionView,
    required this.setActiveSectionView,
    required this.getProjectionMode,
    required this.setProjectionModeState,
    required this.getOrbitProjectionStyle,
    required this.getDisplayStyle,
    required this.setDisplayStyleState,
    required this.getPlanViewRangeMeters,
    required this.getVisibleKinds,
    required this.setVisibleKindsState,
    required this.usesProjectionDefaultVisibility,
    required this.usesProjectionDefaultDisplayStyle,
    required this.hasDeferredProjectDetails,
    required this.stagedProjectLoading,
    required this.interiorDetailsLoaded,
    required this.filterLargeProjectKinds,
    required this.setDraftFloorTopElevationMeters,
    required this.setDraftSurfaceHeightMeters,
    required this.mergeCustomizationsIntoScene,
    required this.applyEngineSceneResult,
    required this.runViewNavigation,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final RenderSceneViewportController viewportController;
  final AuthoringCommandService authoringCommands;
  final UnifiedSceneMutationCoordinator mutationCoordinator;
  final SceneViewService sceneViews;
  final double defaultWallHeightMeters;
  final bool Function() isMounted;
  final RenderScene? Function() getScene;
  final void Function(RenderScene scene) setScene;
  final ViewerEngineSession? Function() getEngineRepository;
  final bool Function() isEngineBacked;
  final int? Function() getActiveLevelId;
  final void Function(int? id) setActiveLevelIdState;
  final RenderSceneSection? Function() getActiveSectionView;
  final void Function(RenderSceneSection? section) setActiveSectionView;
  final RenderSceneProjectionMode Function() getProjectionMode;
  final void Function(RenderSceneProjectionMode mode) setProjectionModeState;
  final RenderSceneOrbitProjectionStyle Function() getOrbitProjectionStyle;
  final RenderSceneDisplayStyle Function() getDisplayStyle;
  final void Function(RenderSceneDisplayStyle style) setDisplayStyleState;
  final double Function() getPlanViewRangeMeters;
  final Set<String> Function() getVisibleKinds;
  final void Function(Set<String> kinds) setVisibleKindsState;
  final bool Function() usesProjectionDefaultVisibility;
  final bool Function() usesProjectionDefaultDisplayStyle;
  final bool Function() hasDeferredProjectDetails;
  final bool Function() stagedProjectLoading;
  final bool Function() interiorDetailsLoaded;
  final Set<String> Function(RenderScene scene, Set<String> defaults)
      filterLargeProjectKinds;
  final void Function(double value) setDraftFloorTopElevationMeters;
  final void Function(double value) setDraftSurfaceHeightMeters;
  final RenderScene Function(RenderScene base) mergeCustomizationsIntoScene;
  final Future<void> Function(
    RenderSceneLoadResult result, {
    required String message,
  }) applyEngineSceneResult;
  final Future<void> Function(Future<void> Function() op) runViewNavigation;
  final void Function(VoidCallback fn) notifyState;

  ViewerViewportScenePolicy get policy => ViewerViewportScenePolicy(
        projectionMode: getProjectionMode(),
        activeLevelId: getActiveLevelId(),
        planViewRangeMeters: getPlanViewRangeMeters(),
      );

  Set<String> defaultVisibleKindsForProjection(RenderScene scene) {
    final defaults = policy.defaultVisibleKinds(scene);
    if (!stagedProjectLoading() || interiorDetailsLoaded()) return defaults;
    return filterLargeProjectKinds(scene, defaults);
  }

  Future<void> attachWallToActiveLevel(
    RenderSceneObject object, {
    required bool constrainToNextLevel,
  }) async {
    final scene = getScene();
    final repository = getEngineRepository();
    final wallId = object.elementId;
    final activeLevelId = getActiveLevelId();
    if (scene == null ||
        repository == null ||
        !isEngineBacked() ||
        wallId == null ||
        activeLevelId == null ||
        object.kindKey != 'wall') {
      notifyState(() {
        uiController.editStatusMessage =
            'Wall attachment requires engine mode and an active level.';
      });
      return;
    }

    final nextLevel =
        constrainToNextLevel ? policy.nextHigherLevel(scene, activeLevelId) : null;
    if (constrainToNextLevel && nextLevel == null) {
      notifyState(() {
        uiController.editStatusMessage =
            'No level above the active level was found for the top constraint.';
      });
      return;
    }

    final parameters = WallElementParameters.fromObject(object);
    final result = await repository.setWallLevelConstraints(
      wallId: wallId,
      baseLevelId: activeLevelId,
      topLevelId: nextLevel?.levelId ?? 0,
      baseOffsetMeters: parameters.baseOffsetMeters,
      topOffsetMeters: parameters.topOffsetMeters,
      heightMode: constrainToNextLevel ? 1 : 0,
    );
    await applyEngineSceneResult(
      result,
      message: constrainToNextLevel
          ? 'Wall active levelga biriktirildi, top ${nextLevel?.name}ga constraint qilindi.'
          : 'Wall active levelga biriktirildi.',
    );
  }

  Future<void> flipWall(RenderSceneObject object) async {
    final wallId = object.elementId;
    if (wallId == null || object.kindKey != 'wall') return;
    try {
      await mutationCoordinator.execute(
        scene: getScene(),
        message: 'Wall orientation flipped.',
        engineAction: (commands) => commands.flipWall(wallId: wallId),
        fallbackAction: (scene) {
          final start = RenderSceneEditor.wallStartPoint(object);
          final end = RenderSceneEditor.wallEndPoint(object);
          if (start == null || end == null) return scene;
          return RenderSceneEditor.setWallAxis(
            scene: scene,
            wall: object,
            start: end,
            end: start,
          );
        },
      );
    } catch (e) {
      notifyState(() {
        uiController.editStatusMessage = 'Flip wall failed: $e';
      });
    }
  }

  Future<void> toggleWallJoin(RenderSceneObject object) async {
    final wallId = object.elementId;
    if (wallId == null || object.kindKey != 'wall') return;
    final disallowStart = object.metadata['disallow_join_start'] == 'true' ||
        object.metadata['disallow_join_start'] == true;
    final disallowEnd = object.metadata['disallow_join_end'] == 'true' ||
        object.metadata['disallow_join_end'] == true;
    final allowed = disallowStart || disallowEnd;
    try {
      if (isEngineBacked() && getEngineRepository() != null) {
        final result = await authoringCommands.setWallJoinAllowed(
          wallId: wallId,
          startAllowed: allowed,
          endAllowed: allowed,
        );
        await applyEngineSceneResult(
          result,
          message: allowed
              ? 'Wall joins allowed (rejoined).'
              : 'Wall joins disallowed (unjoined).',
        );
      }
    } catch (e) {
      notifyState(() {
        uiController.editStatusMessage = 'Wall join toggle failed: $e';
      });
    }
  }

  Future<void> setActiveLevel(int? levelId) {
    if (!isMounted() || uiController.workspaceBusy) return Future<void>.value();
    return runViewNavigation(() => setActiveLevelNow(levelId));
  }

  Future<void> setActiveLevelNow(
    int? levelId, {
    RenderSceneProjectionMode? targetProjectionMode,
  }) async {
    final initialScene = getScene();
    final effectiveMode = targetProjectionMode ?? getProjectionMode();
    final nativeCacheActive = viewportController.hasNativeGeometry;
    final retainedNativeSceneActive =
        viewportController.hasRetainableNativeScene;
    final wasGeneratedSection = getActiveSectionView() != null;
    if (initialScene == null ||
        levelId == null ||
        (getActiveLevelId() == levelId &&
            !wasGeneratedSection &&
            getProjectionMode() == effectiveMode)) {
      return;
    }

    var authoritativeScene = initialScene;
    if (wasGeneratedSection) {
      notifyState(() => setActiveSectionView(null));
      await viewportController.setSectionView(null);
    }

    if (isEngineBacked() && getEngineRepository() != null) {
      final levelResult = await sceneViews.activateLevel(levelId);
      if (!isMounted()) return;
      if (levelResult.scene == null) {
        final detail = levelResult.errors.isEmpty
            ? 'The engine returned an empty RenderScene.'
            : levelResult.errors.join('\n');
        debugPrint('[Viewer] Level $levelId activation warning: $detail');
        uiController.engineLoadDiagnostic = detail;
        authoritativeScene = initialScene;
      } else if (levelResult.scene!.objects.length >=
          initialScene.objects.length) {
        authoritativeScene = levelResult.scene!;
      } else {
        final fullResult = await sceneViews.setFullSceneRenderScope(true);
        if (!isMounted()) return;
        if (fullResult.scene != null &&
            fullResult.scene!.objects.length >= initialScene.objects.length) {
          authoritativeScene = fullResult.scene!;
        } else {
          authoritativeScene = initialScene;
          uiController.engineLoadDiagnostic = fullResult.errors.isEmpty
              ? 'Full-building render scope returned no scene.'
              : fullResult.errors.join('\n');
        }
      }
    }

    final mergedScene = mergeCustomizationsIntoScene(authoritativeScene);
    final level =
        mergedScene.levelById(levelId) ?? initialScene.levelById(levelId);
    notifyState(() {
      setScene(mergedScene);
      setActiveLevelIdState(levelId);
      setProjectionModeState(effectiveMode);
      setDraftFloorTopElevationMeters(level?.elevationMeters ?? 0.0);
      setDraftSurfaceHeightMeters(
        level?.defaultWallHeightMeters ?? defaultWallHeightMeters,
      );
      uiController.statusMessage = level == null
          ? 'Active level changed.'
          : '${level.name} · active level';
      if (usesProjectionDefaultVisibility()) {
        setVisibleKindsState(defaultVisibleKindsForProjection(mergedScene));
      } else {
        setVisibleKindsState(
          policy.sanitizeVisibleKinds(
            visibleKinds: getVisibleKinds(),
            scene: policy.sceneForViewport(mergedScene),
          ),
        );
      }
      if (usesProjectionDefaultDisplayStyle()) {
        setDisplayStyleState(policy.defaultDisplayStyle);
      }
    });

    await viewportController.setActiveLevelId(levelId);
    await viewportController.updateRenderScene(
      ViewerViewportScenePolicy(
        projectionMode: effectiveMode,
        activeLevelId: levelId,
        planViewRangeMeters: getPlanViewRangeMeters(),
      ).sceneForViewport(mergedScene),
      resetView: true,
      preserveNativeGeometry: nativeCacheActive || retainedNativeSceneActive,
      syncCompatibilitySceneWithNativeGeometry:
          nativeCacheActive || retainedNativeSceneActive,
      payloadProjectionMode: effectiveMode,
    );
    await viewportController.setVisibleKinds(getVisibleKinds());
    await viewportController.setProjectionMode(effectiveMode);
    await viewportController.setOrbitProjectionStyle(getOrbitProjectionStyle());
    await viewportController.setDisplayStyle(getDisplayStyle());
    await viewportController.selectElement(null);
    await viewportController.highlightElement(null);
    await viewportController.fitCamera();
  }
}
