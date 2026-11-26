import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../../core/application/concurrency/async_serial_queue.dart';
import '../../../core/application/engine/viewer_bim_cache_gateway.dart';
import '../../../core/application/engine/viewer_engine_contracts.dart';
import '../../../core/application/engine/viewer_project_session.dart';
import '../../../core/application/render_scene/render_scene_models.dart';
import '../../../core/infrastructure/storage/app_project_storage.dart';
import '../../viewer/application/scene_view_service.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../application/import/large_project_load_policy.dart';
import '../application/project_session_controller.dart';

/// Coordinates staged background hydration (openings, full structural envelope,
/// interior details, and native BIM runtime cache compilation).
class ProjectStagedLoadingCoordinator {
  const ProjectStagedLoadingCoordinator({
    required this.uiController,
    required this.projectSession,
    required this.sceneViews,
    required this.viewportController,
    required this.sceneCommitQueue,
    required this.isMounted,
    required this.getScene,
    required this.getSceneDataRevision,
    required this.getLoadGeneration,
    required this.hasDeferredProjectDetails,
    required this.isEngineBacked,
    required this.setInteriorDetailsLoaded,
    required this.getActiveLevelId,
    required this.getProjectionMode,
    required this.getVisibleKinds,
    required this.setVisibleKindsState,
    required this.usesProjectionDefaultVisibility,
    required this.defaultVisibleKindsForProjection,
    required this.sanitizeVisibleKinds,
    required this.ensurePlanCoreVisibility,
    required this.sceneForViewport,
    required this.applyLoadResult,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final ProjectSessionController<ViewerEngineSession> projectSession;
  final SceneViewService sceneViews;
  final RenderSceneViewportController viewportController;
  final AsyncSerialQueue sceneCommitQueue;
  final bool Function() isMounted;
  final RenderScene? Function() getScene;
  final int Function() getSceneDataRevision;
  final int Function() getLoadGeneration;
  final bool Function() hasDeferredProjectDetails;
  final bool Function() isEngineBacked;
  final void Function(bool loaded) setInteriorDetailsLoaded;
  final int? Function() getActiveLevelId;
  final RenderSceneProjectionMode Function() getProjectionMode;
  final Set<String> Function() getVisibleKinds;
  final void Function(Set<String> kinds) setVisibleKindsState;
  final bool Function() usesProjectionDefaultVisibility;
  final Set<String> Function(RenderScene scene) defaultVisibleKindsForProjection;
  final Set<String> Function({
    required Set<String> visibleKinds,
    required RenderScene scene,
  }) sanitizeVisibleKinds;
  final Set<String> Function(Set<String> kinds, RenderScene scene)
      ensurePlanCoreVisibility;
  final RenderScene Function(RenderScene scene) sceneForViewport;
  final Future<void> Function(
    RenderSceneLoadResult result, {
    required String sourceLabel,
    bool preserveViewport,
    int? expectedSceneDataRevision,
  }) applyLoadResult;
  final void Function(VoidCallback fn) notifyState;

  void hydrateSecondaryScene({
    required ViewerEngineSession session,
    required int generation,
    required String sourceLabel,
  }) {
    final expectedSceneDataRevision = getSceneDataRevision();
    unawaited(() async {
      await Future<void>.delayed(Duration.zero);
      if (!_canCommitStagedLoad(
        session: session,
        generation: generation,
        expectedSceneDataRevision: expectedSceneDataRevision,
      )) {
        return;
      }
      notifyState(() {
        uiController.statusMessage = '$sourceLabel · loading details...';
      });
      try {
        final result = getProjectionMode() == RenderSceneProjectionMode.topDown
            ? await sceneViews.refresh()
            : await sceneViews.setFullSceneRenderScope(true);
        if (!_canCommitStagedLoad(
          session: session,
          generation: generation,
          expectedSceneDataRevision: expectedSceneDataRevision,
        )) {
          return;
        }
        await sceneCommitQueue.run(
          () => applyLoadResult(
            result,
            sourceLabel: '$sourceLabel · details',
            preserveViewport: true,
            expectedSceneDataRevision: expectedSceneDataRevision,
          ),
        );
      } catch (error) {
        if (!isMounted() ||
            generation != getLoadGeneration() ||
            !identical(projectSession.session, session)) {
          return;
        }
        notifyState(() {
          uiController.engineLoadDiagnostic =
              'Secondary details deferred: $error';
          uiController.statusMessage = '$sourceLabel · core scene ready';
        });
      }
    }());
  }

  Future<String?> compileNativeBimCacheIfSupported(
    ViewerEngineSession session,
  ) async {
    if (session is! ViewerBimRuntimeCacheGateway ||
        viewportController.backend != RenderSceneViewportBackend.native) {
      return null;
    }
    try {
      final projectDir = await AppProjectStorage.projectDirectory();
      final cacheDir = Directory(
        '${projectDir.path}${Platform.pathSeparator}runtime-cache',
      );
      if (!await cacheDir.exists()) {
        await cacheDir.create(recursive: true);
      }
      final cachePath =
          '${cacheDir.path}${Platform.pathSeparator}session_${session.hashCode}.bimcache';
      final sourceKey = 'session:${session.hashCode}';

      await (session as ViewerBimRuntimeCacheGateway).compileBimRuntimeCache(
        sourceIfcPath: sourceKey,
        cachePath: cachePath,
      );
      return cachePath;
    } catch (_) {
      return null;
    }
  }

  void scheduleStagedProjectLoading({
    required ViewerEngineSession session,
    required int generation,
    required String sourceLabel,
  }) {
    final expectedSceneDataRevision = getSceneDataRevision();
    unawaited(() async {
      await Future<void>.delayed(const Duration(milliseconds: 220));
      if (!_canCommitStagedLoad(
        session: session,
        generation: generation,
        expectedSceneDataRevision: expectedSceneDataRevision,
      )) {
        return;
      }
      if (getProjectionMode() != RenderSceneProjectionMode.topDown) {
        final alreadyFullPrimary =
            getScene()?.source.contains('full primary') ?? false;
        if (!alreadyFullPrimary) {
          try {
            final cachePath = await compileNativeBimCacheIfSupported(session);
            if (cachePath != null) {
              if (!_canCommitStagedLoad(
                session: session,
                generation: generation,
                expectedSceneDataRevision: expectedSceneDataRevision,
              )) {
                return;
              }
              final bridgeReady = await viewportController.waitForNativeBridge();
              if (!_canCommitStagedLoad(
                session: session,
                generation: generation,
                expectedSceneDataRevision: expectedSceneDataRevision,
              )) {
                return;
              }
              if (bridgeReady && isMounted()) {
                final payload = await viewportController.prepareNativeBimCache(
                  sourceIfcPath: 'session:${session.hashCode}',
                  cachePath: cachePath,
                );
                if (!_canCommitStagedLoad(
                  session: session,
                  generation: generation,
                  expectedSceneDataRevision: expectedSceneDataRevision,
                )) {
                  return;
                }
                final currentScene = getScene();
                if (payload != null && currentScene != null && isMounted()) {
                  await viewportController.setActiveLevelId(getActiveLevelId());
                  await viewportController.updateRenderScene(
                    sceneForViewport(currentScene),
                    preserveNativeGeometry: true,
                  );
                  return;
                }
              }
            }

            final fullPrimary = await sceneViews.refreshFullPrimary();
            if (!_canCommitStagedLoad(
              session: session,
              generation: generation,
              expectedSceneDataRevision: expectedSceneDataRevision,
            )) {
              return;
            }
            await sceneCommitQueue.run(
              () => applyLoadResult(
                fullPrimary,
                sourceLabel: '$sourceLabel · structural envelope',
                preserveViewport: true,
                expectedSceneDataRevision: expectedSceneDataRevision,
              ),
            );
          } catch (_) {}
        }
        return;
      }

      try {
        final existingScene = getScene();
        final alreadyHasOpenings = existingScene != null &&
            existingScene.kindCounts.keys.any(
              LargeProjectLoadPolicy.openingKinds.contains,
            );
        if (!alreadyHasOpenings) {
          final result = await sceneViews.refreshOpenings();
          if (!_canCommitStagedLoad(
            session: session,
            generation: generation,
            expectedSceneDataRevision: expectedSceneDataRevision,
          )) {
            return;
          }
          await sceneCommitQueue.run(
            () => applyLoadResult(
              result,
              sourceLabel: '$sourceLabel · openings',
              preserveViewport: true,
              expectedSceneDataRevision: expectedSceneDataRevision,
            ),
          );
          if (!_canCommitStagedLoad(
            session: session,
            generation: generation,
            expectedSceneDataRevision: expectedSceneDataRevision,
          )) {
            return;
          }
        }
        final scene = getScene();
        if (scene == null) return;
        final openingKinds = LargeProjectLoadPolicy.openingKindsFor(
          scene,
          getVisibleKinds(),
        );
        notifyState(() {
          setVisibleKindsState(openingKinds);
          uiController.statusMessage = '$sourceLabel · walls and openings ready';
        });
        await viewportController.setVisibleKinds(openingKinds);
      } catch (error) {
        if (!_canCommitStagedLoad(
          session: session,
          generation: generation,
          expectedSceneDataRevision: expectedSceneDataRevision,
        )) {
          return;
        }
        notifyState(() {
          uiController.engineLoadDiagnostic = 'Opening stage deferred: $error';
          uiController.statusMessage = '$sourceLabel · core scene ready';
        });
      }
    }());
  }

  bool _canCommitStagedLoad({
    required ViewerEngineSession session,
    required int generation,
    required int expectedSceneDataRevision,
  }) {
    return isMounted() &&
        generation == getLoadGeneration() &&
        expectedSceneDataRevision == getSceneDataRevision() &&
        identical(projectSession.session, session);
  }

  Future<void> loadInteriorProjectDetails({bool background = false}) async {
    if (!hasDeferredProjectDetails() ||
        (!background && uiController.isBusy) ||
        !isMounted()) {
      return;
    }
    final session = projectSession.session;
    if (session == null || !isEngineBacked()) return;
    final generation = getLoadGeneration();
    final expectedSceneDataRevision = getSceneDataRevision();
    notifyState(() {
      if (!background) uiController.isBusy = true;
      uiController.loadError = null;
      uiController.statusMessage = 'Loading interior elements and families...';
    });
    try {
      final result = await sceneViews.setFullSceneRenderScope(true);
      if (!_canCommitStagedLoad(
        session: session,
        generation: generation,
        expectedSceneDataRevision: expectedSceneDataRevision,
      )) {
        return;
      }
      await applyLoadResult(
        result,
        sourceLabel: 'Interior details',
        preserveViewport: true,
        expectedSceneDataRevision: expectedSceneDataRevision,
      );
      final scene = getScene();
      if (scene == null ||
          !_canCommitStagedLoad(
            session: session,
            generation: generation,
            expectedSceneDataRevision: expectedSceneDataRevision,
          )) {
        return;
      }
      notifyState(() {
        uiController.isBusy = false;
        setInteriorDetailsLoaded(true);
        final detailKinds = usesProjectionDefaultVisibility()
            ? defaultVisibleKindsForProjection(scene)
            : sanitizeVisibleKinds(
                visibleKinds: getVisibleKinds(),
                scene: sceneForViewport(scene),
              );
        setVisibleKindsState(ensurePlanCoreVisibility(detailKinds, scene));
        uiController.statusMessage = 'Interior elements and families ready';
      });
      await viewportController.setVisibleKinds(getVisibleKinds());
    } catch (error) {
      if (!isMounted() || generation != getLoadGeneration()) return;
      notifyState(() {
        uiController.isBusy = false;
        uiController.loadError = error.toString();
        uiController.statusMessage = 'Interior details could not be loaded.';
      });
    }
  }
}
