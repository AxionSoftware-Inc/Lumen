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
import '../../viewer/presentation/workspace/workspace_session_state.dart';
import '../application/import/large_project_load_policy.dart';
import '../application/project_session_controller.dart';
import 'project_workspace_bridge.dart';

/// Coordinates staged background hydration (openings, full structural envelope,
/// interior details, and native BIM runtime cache compilation).
class ProjectStagedLoadingCoordinator {
  const ProjectStagedLoadingCoordinator({
    required this.bridge,
    required this.hub,
  });

  final ProjectWorkspaceBridge bridge;
  final ProjectCoordinatorHub hub;

  ViewerWorkspaceUiController get uiController => bridge.uiController;
  WorkspaceSessionState get sessionState => bridge.sessionState;
  ProjectSessionController<ViewerEngineSession> get projectSession =>
      bridge.projectSession;
  SceneViewService get sceneViews => bridge.sceneViews;
  RenderSceneViewportController get viewportController =>
      bridge.viewportController;
  AsyncSerialQueue get sceneCommitQueue => bridge.sceneCommitQueue;
  bool Function() get isMounted => bridge.isMounted;
  int getSceneDataRevision() => bridge.sessionState.sceneDataRevision;
  int getLoadGeneration() => bridge.sessionState.sceneLoadGeneration;
  bool isEngineBacked() => bridge.isEngineBacked;
  bool usesProjectionDefaultVisibility() =>
      bridge.sessionState.usesProjectionDefaultVisibility;
  Set<String> defaultVisibleKindsForProjection(RenderScene scene) =>
      bridge.defaultVisibleKindsForProjection(scene);
  Set<String> sanitizeVisibleKinds({
    required Set<String> visibleKinds,
    required RenderScene scene,
  }) =>
      bridge.sanitizeVisibleKinds(visibleKinds: visibleKinds, scene: scene);
  Set<String> ensurePlanCoreVisibility(Set<String> kinds, RenderScene scene) =>
      bridge.ensurePlanCoreVisibility(kinds, scene);
  RenderScene sceneForViewport(RenderScene scene) =>
      bridge.sceneForViewport(scene);
  Future<void> applyLoadResult(
    RenderSceneLoadResult result, {
    required String sourceLabel,
    bool resetProjectChanges = false,
    bool preserveViewport = false,
    bool nativeGeometryAlreadyLoaded = false,
    int? expectedSceneDataRevision,
  }) =>
      hub.lifecycle.applyLoadResult(
        result,
        sourceLabel: sourceLabel,
        resetProjectChanges: resetProjectChanges,
        preserveViewport: preserveViewport,
        nativeGeometryAlreadyLoaded: nativeGeometryAlreadyLoaded,
        expectedSceneDataRevision: expectedSceneDataRevision,
      );
  void Function(VoidCallback fn) get notifyState => bridge.notifyState;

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
        final result = sessionState.projectionMode == RenderSceneProjectionMode.topDown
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
            nativeGeometryAlreadyLoaded: viewportController.hasNativeGeometry,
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
      final cacheFileName = 'session_${session.hashCode}.bimcache';
      final cachePath =
          '${cacheDir.path}${Platform.pathSeparator}$cacheFileName';
      final sourceKey = 'session:${session.hashCode}';

      await (session as ViewerBimRuntimeCacheGateway).compileBimRuntimeCache(
        sourceIfcPath: sourceKey,
        cachePath: cachePath,
      );
      unawaited(() async {
        try {
          await for (final entity in cacheDir.list(followLinks: false)) {
            if (entity is File) {
              final name = entity.uri.pathSegments.last;
              if (name.startsWith('session_') &&
                  name.endsWith('.bimcache') &&
                  name != cacheFileName) {
                await entity.delete();
              }
            }
          }
        } catch (_) {}
      }());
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
      if (sessionState.projectionMode == RenderSceneProjectionMode.topDown) {
        unawaited(() async {
          try {
            final cachePath = await compileNativeBimCacheIfSupported(session);
            if (cachePath == null ||
                !_canCommitStagedLoad(
                  session: session,
                  generation: generation,
                  expectedSceneDataRevision: expectedSceneDataRevision,
                )) {
              return;
            }
            final bridgeReady = await viewportController.waitForNativeBridge();
            if (!bridgeReady ||
                !isMounted() ||
                !_canCommitStagedLoad(
                  session: session,
                  generation: generation,
                  expectedSceneDataRevision: expectedSceneDataRevision,
                )) {
              return;
            }
            final payload = await viewportController.prepareNativeBimCache(
              sourceIfcPath: 'session:${session.hashCode}',
              cachePath: cachePath,
            );
            final currentScene = sessionState.scene;
            if (payload != null && currentScene != null && isMounted()) {
              await viewportController.setActiveLevelId(
                sessionState.projectionMode == RenderSceneProjectionMode.topDown
                    ? sessionState.activeLevelId
                    : null,
              );
              await viewportController.updateRenderScene(
                sceneForViewport(currentScene),
                resetView: false,
                preserveNativeGeometry: true,
                syncCompatibilitySceneWithNativeGeometry:
                    sessionState.projectionMode ==
                        RenderSceneProjectionMode.topDown,
                visibleKinds: sessionState.visibleKinds,
              );
            }
          } catch (_) {}
        }());
      }
      if (sessionState.projectionMode != RenderSceneProjectionMode.topDown) {
        final alreadyFullPrimary =
            sessionState.scene?.source.contains('full primary') ?? false;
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
                final currentScene = sessionState.scene;
                if (payload != null && currentScene != null && isMounted()) {
                  await viewportController.setActiveLevelId(sessionState.activeLevelId);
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
        final existingScene = sessionState.scene;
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
              nativeGeometryAlreadyLoaded: viewportController.hasNativeGeometry,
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
        final scene = sessionState.scene;
        if (scene == null) return;
        final openingKinds = LargeProjectLoadPolicy.openingKindsFor(
          scene,
          sessionState.visibleKinds,
        );
        notifyState(() {
          sessionState.visibleKinds = openingKinds;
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
    if (!sessionState.hasDeferredProjectDetails ||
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
        nativeGeometryAlreadyLoaded: viewportController.hasNativeGeometry,
        expectedSceneDataRevision: expectedSceneDataRevision,
      );
      final scene = sessionState.scene;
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
        sessionState.interiorDetailsLoaded = true;
        final detailKinds = usesProjectionDefaultVisibility()
            ? defaultVisibleKindsForProjection(scene)
            : sanitizeVisibleKinds(
                visibleKinds: sessionState.visibleKinds,
                scene: sceneForViewport(scene),
              );
        sessionState.visibleKinds = ensurePlanCoreVisibility(detailKinds, scene);
        uiController.statusMessage = 'Interior elements and families ready';
      });
      await viewportController.setVisibleKinds(sessionState.visibleKinds);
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
