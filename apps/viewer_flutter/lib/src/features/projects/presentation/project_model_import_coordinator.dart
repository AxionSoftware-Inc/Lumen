import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../../app/composition/project_model_import_session_loader.dart';
import '../../../core/application/engine/viewer_engine_contracts.dart';
import '../../../core/application/engine/viewer_project_session.dart';
import '../../../core/application/render_scene/render_scene_models.dart';
import '../../viewer/application/workspace/view_workspace_store.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../viewer/presentation/workspace/workspace_session_state.dart';
import '../application/import/large_project_load_policy.dart';
import '../application/import/model_import_models.dart';
import '../application/project_lifecycle_service.dart';
import '../application/project_session_controller.dart';
import '../infrastructure/import/model_import_service.dart';
import 'project_workspace_bridge.dart';

/// Coordinates external 3D/BIM model file importing (IFC, DXF, image underlays)
/// and optional native runtime cache acceleration.
class ProjectModelImportCoordinator {
  const ProjectModelImportCoordinator({
    required this.bridge,
    required this.hub,
  });

  final ProjectWorkspaceBridge bridge;
  final ProjectCoordinatorHub hub;

  ViewerWorkspaceUiController get uiController => bridge.uiController;
  WorkspaceSessionState get sessionState => bridge.sessionState;
  ProjectLifecycleService<ViewerEngineSession> get projectLifecycle =>
      bridge.projectLifecycle;
  ProjectSessionController<ViewerEngineSession> get projectSession =>
      bridge.projectSession;
  RenderSceneViewportController get viewportController =>
      bridge.viewportController;
  ViewWorkspaceStore get viewWorkspace => bridge.viewWorkspace;
  int get nativeFirstIfcThresholdBytes => bridge.nativeFirstIfcThresholdBytes;
  bool Function() get isMounted => bridge.isMounted;
  ViewerEngineSession? getEngineRepository() => bridge.engineRepository;
  int nextLoadGeneration() => ++bridge.sessionState.sceneLoadGeneration;
  int getLoadGeneration() => bridge.sessionState.sceneLoadGeneration;
  RenderScene sceneForViewport(RenderScene scene) =>
      bridge.sceneForViewport(scene);
  Future<void> writeRecoveryAutosave({bool ignoreBusy = false}) =>
      hub.storage.writeRecoveryAutosave(ignoreBusy: ignoreBusy);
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
  void scheduleStagedProjectLoading({
    required ViewerEngineSession session,
    required int generation,
    required String sourceLabel,
  }) =>
      hub.stagedLoading.scheduleStagedProjectLoading(
        session: session,
        generation: generation,
        sourceLabel: sourceLabel,
      );
  void hydrateSecondaryScene({
    required ViewerEngineSession session,
    required int generation,
    required String sourceLabel,
  }) =>
      hub.stagedLoading.hydrateSecondaryScene(
        session: session,
        generation: generation,
        sourceLabel: sourceLabel,
      );
  void Function(VoidCallback fn) get notifyState => bridge.notifyState;

  Future<void> loadBundledVisualizationSample() async {
    try {
      final asset =
          await rootBundle.load('assets/visualization/bedroom_interior.glb');
      final file = File(
          '${Directory.systemTemp.path}${Platform.pathSeparator}lumen_bedroom_interior.glb');
      await file.writeAsBytes(
          asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes),
          flush: true);
      if (!isMounted()) return;
      await loadModelPath(file.path,
          projectName: 'Bedroom visualization sample.glb');
    } catch (error) {
      if (!isMounted()) return;
      notifyState(() {
        uiController.isBusy = false;
        uiController.loadError = error.toString();
        uiController.statusMessage = 'Default scene could not be loaded.';
      });
    }
  }

  Future<void> importModelFile() async {
    if (uiController.isBusy) return;
    final importService = ModelImportService<ViewerEngineSession>.standard(
      lifecycle: ProjectModelImportSessionLoader(projectLifecycle),
    );
    try {
      final typeGroup = XTypeGroup(
        label: 'BIM / 3D models',
        extensions: importService.registry.extensions,
        mimeTypes: const <String>['*/*'],
      );
      final file = await openFile(
        acceptedTypeGroups: <XTypeGroup>[typeGroup],
      );
      if (file == null || !isMounted()) return;
      await loadModelPath(file.path, projectName: file.name);
    } catch (error) {
      if (!isMounted()) return;
      notifyState(() {
        uiController.isBusy = false;
        uiController.loadError = error.toString();
        uiController.statusMessage = 'Model import failed.';
      });
    }
  }

  Future<void> loadModelPath(
    String path, {
    required String projectName,
  }) async {
    if (uiController.isBusy) return;
    final generation = nextLoadGeneration();
    final importService = ModelImportService<ViewerEngineSession>.standard(
      lifecycle: ProjectModelImportSessionLoader(projectLifecycle),
    );
    ModelImportCandidate<ViewerEngineSession>? candidate;
    var committed = false;
    try {
      notifyState(() {
        uiController.isBusy = true;
        uiController.loadError = null;
        sessionState.activeSectionView = null;
        uiController.statusMessage = 'Reading $projectName...';
      });

      final sourceStat = await File(path).stat();
      final staged = LargeProjectLoadPolicy.shouldStage(
        sourceBytes: sourceStat.size,
      );
      sessionState.stagedProjectLoading = staged;
      sessionState.interiorDetailsLoaded = false;
      final releaseActiveWorkspace =
          sourceStat.type == FileSystemEntityType.file &&
              sourceStat.size >= nativeFirstIfcThresholdBytes &&
              (sessionState.scene != null || getEngineRepository() != null);
      if (releaseActiveWorkspace) {
        await writeRecoveryAutosave(ignoreBusy: true);
        notifyState(() {
          uiController.statusMessage =
              'Freeing tablet memory for $projectName...';
          sessionState.scene = null;
        });
        await viewportController.clearScene();
        projectSession.dispose();
        viewWorkspace.clearSheetCache();
      }

      candidate = await importService.prepare(
        path: path,
        displayName: projectName,
      );
      if (!isMounted() || generation != getLoadGeneration()) {
        candidate.session.dispose();
        return;
      }

      final importedSession = candidate.session;
      final source = candidate.source;
      final initialScene = candidate.initialScene;
      final runtimeCachePath = candidate.runtimeCachePath;
      final origin = candidate.origin;

      projectSession.activate(importedSession);
      committed = true;
      sessionState.currentProjectName = projectName;
      uiController.engineLoadDiagnostic = null;

      await applyLoadResult(
        initialScene,
        sourceLabel: origin == ModelImportOrigin.semanticCache
            ? '$projectName · semantic cache'
            : projectName,
        resetProjectChanges: true,
      );
      if (!isMounted() || generation != getLoadGeneration()) return;

      if (staged) {
        scheduleStagedProjectLoading(
          session: importedSession,
          generation: generation,
          sourceLabel: projectName,
        );
      } else {
        hydrateSecondaryScene(
          session: importedSession,
          generation: generation,
          sourceLabel: projectName,
        );
      }

      if (viewportController.backend == RenderSceneViewportBackend.native) {
        if (runtimeCachePath != null &&
            source.format.supportsNativeRuntimeCache &&
            source.format.id == 'ifc') {
          _prepareImportedRuntimeCache(
            sourcePath: source.path,
            cachePath: runtimeCachePath,
            session: importedSession,
            generation: generation,
            sourceLabel: projectName,
          );
        } else if (staged ||
            LargeProjectLoadPolicy.shouldStage(
              sourceBytes: sourceStat.size,
              scene: initialScene.scene,
            ) ||
            (initialScene.scene?.objectCount ?? 0) >= 1500) {
          _prepareSessionRuntimeCache(
            session: importedSession,
            generation: generation,
            sourceLabel: projectName,
          );
        }
      }
    } catch (error) {
      if (!committed) candidate?.session.dispose();
      if (!isMounted()) return;
      notifyState(() {
        uiController.isBusy = false;
        uiController.loadError = error.toString();
        uiController.statusMessage = 'Model import failed.';
      });
    }
  }

  void _prepareSessionRuntimeCache({
    required ViewerEngineSession session,
    required int generation,
    required String sourceLabel,
  }) {
    unawaited(() async {
      await Future<void>.delayed(Duration.zero);
      if (!isMounted() ||
          generation != getLoadGeneration() ||
          !identical(projectSession.session, session)) {
        return;
      }
      try {
        final cachePath =
            await hub.stagedLoading.compileNativeBimCacheIfSupported(session);
        if (cachePath == null ||
            !isMounted() ||
            generation != getLoadGeneration() ||
            !identical(projectSession.session, session)) {
          return;
        }
        final bridgeReady = await viewportController.waitForNativeBridge();
        if (!bridgeReady ||
            !isMounted() ||
            generation != getLoadGeneration() ||
            !identical(projectSession.session, session)) {
          return;
        }
        notifyState(() {
          uiController.statusMessage = '$sourceLabel · optimizing native 3D...';
        });
        final payload = await viewportController.prepareNativeBimCache(
          sourceIfcPath: 'session:${session.hashCode}',
          cachePath: cachePath,
        );
        if (payload == null ||
            !isMounted() ||
            generation != getLoadGeneration() ||
            !identical(projectSession.session, session)) {
          return;
        }
        final semanticScene = sessionState.scene;
        if (semanticScene != null) {
          await viewportController.setActiveLevelId(sessionState.activeLevelId);
          await viewportController.updateRenderScene(
            sceneForViewport(semanticScene),
            resetView: false,
            preserveNativeGeometry: true,
            syncCompatibilitySceneWithNativeGeometry:
                sessionState.projectionMode ==
                    RenderSceneProjectionMode.topDown,
            visibleKinds: sessionState.visibleKinds,
          );
          await viewportController
              .setProjectionMode(sessionState.projectionMode);
          await viewportController.setOrbitProjectionStyle(
            sessionState.orbitProjectionStyle,
          );
          await viewportController.setDisplayStyle(sessionState.displayStyle);
        }
        if (isMounted() && generation == getLoadGeneration()) {
          notifyState(() {
            uiController.statusMessage = '$sourceLabel · native 3D ready';
          });
        }
      } catch (error) {
        if (!isMounted() || generation != getLoadGeneration()) return;
        notifyState(() {
          uiController.engineLoadDiagnostic =
              'Native import cache deferred: $error';
          uiController.statusMessage = '$sourceLabel · semantic model ready';
        });
      }
    }());
  }

  void _prepareImportedRuntimeCache({
    required String sourcePath,
    required String cachePath,
    required ViewerEngineSession session,
    required int generation,
    required String sourceLabel,
  }) {
    unawaited(() async {
      await Future<void>.delayed(Duration.zero);
      if (!isMounted() ||
          generation != getLoadGeneration() ||
          !identical(projectSession.session, session)) {
        return;
      }
      try {
        final bridgeReady = await viewportController.waitForNativeBridge();
        if (!bridgeReady || !isMounted()) return;
        notifyState(() {
          uiController.statusMessage = '$sourceLabel · optimizing native 3D...';
        });
        final payload = await viewportController.prepareNativeBimCache(
          sourceIfcPath: sourcePath,
          cachePath: cachePath,
        );
        if (payload == null ||
            !isMounted() ||
            generation != getLoadGeneration() ||
            !identical(projectSession.session, session)) {
          return;
        }

        final semanticScene = sessionState.scene;
        if (semanticScene != null) {
          await viewportController.setActiveLevelId(sessionState.activeLevelId);
          await viewportController.updateRenderScene(
            sceneForViewport(semanticScene),
            resetView: false,
            preserveNativeGeometry: true,
            syncCompatibilitySceneWithNativeGeometry:
                sessionState.projectionMode ==
                    RenderSceneProjectionMode.topDown,
            visibleKinds: sessionState.visibleKinds,
          );
          await viewportController
              .setProjectionMode(sessionState.projectionMode);
          await viewportController.setOrbitProjectionStyle(
            sessionState.orbitProjectionStyle,
          );
          await viewportController.setDisplayStyle(sessionState.displayStyle);
        }
        if (isMounted() && generation == getLoadGeneration()) {
          notifyState(() {
            uiController.statusMessage = '$sourceLabel · native 3D ready';
          });
        }
      } catch (error) {
        if (!isMounted() || generation != getLoadGeneration()) return;
        notifyState(() {
          uiController.engineLoadDiagnostic =
              'Native import cache deferred: $error';
          uiController.statusMessage = '$sourceLabel · semantic model ready';
        });
      }
    }());
  }
}
