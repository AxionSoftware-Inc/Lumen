import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';

import '../../../app/composition/project_model_import_session_loader.dart';
import '../../../core/application/engine/viewer_engine_contracts.dart';
import '../../../core/application/engine/viewer_project_session.dart';
import '../../../core/application/render_scene/render_scene_models.dart';
import '../../viewer/application/workspace/view_workspace_store.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../application/import/large_project_load_policy.dart';
import '../application/import/model_import_models.dart';
import '../application/project_lifecycle_service.dart';
import '../application/project_session_controller.dart';
import '../infrastructure/import/model_import_service.dart';

/// Coordinates external 3D/BIM model file importing (IFC, DXF, image underlays)
/// and optional native runtime cache acceleration.
class ProjectModelImportCoordinator {
  const ProjectModelImportCoordinator({
    required this.uiController,
    required this.projectLifecycle,
    required this.projectSession,
    required this.viewportController,
    required this.viewWorkspace,
    required this.nativeFirstIfcThresholdBytes,
    required this.isMounted,
    required this.getScene,
    required this.setScene,
    required this.getEngineRepository,
    required this.nextLoadGeneration,
    required this.getLoadGeneration,
    required this.setStagedProjectLoading,
    required this.setInteriorDetailsLoaded,
    required this.setActiveSectionView,
    required this.setCurrentProjectName,
    required this.getActiveLevelId,
    required this.getProjectionMode,
    required this.getOrbitProjectionStyle,
    required this.getDisplayStyle,
    required this.getVisibleKinds,
    required this.sceneForViewport,
    required this.writeRecoveryAutosave,
    required this.applyLoadResult,
    required this.scheduleStagedProjectLoading,
    required this.hydrateSecondaryScene,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final ProjectLifecycleService<ViewerEngineSession> projectLifecycle;
  final ProjectSessionController<ViewerEngineSession> projectSession;
  final RenderSceneViewportController viewportController;
  final ViewWorkspaceStore viewWorkspace;
  final int nativeFirstIfcThresholdBytes;
  final bool Function() isMounted;
  final RenderScene? Function() getScene;
  final void Function(RenderScene? scene) setScene;
  final ViewerEngineSession? Function() getEngineRepository;
  final int Function() nextLoadGeneration;
  final int Function() getLoadGeneration;
  final void Function(bool staged) setStagedProjectLoading;
  final void Function(bool loaded) setInteriorDetailsLoaded;
  final void Function(RenderSceneSection? section) setActiveSectionView;
  final void Function(String name) setCurrentProjectName;
  final int? Function() getActiveLevelId;
  final RenderSceneProjectionMode Function() getProjectionMode;
  final RenderSceneOrbitProjectionStyle Function() getOrbitProjectionStyle;
  final RenderSceneDisplayStyle Function() getDisplayStyle;
  final Set<String> Function() getVisibleKinds;
  final RenderScene Function(RenderScene scene) sceneForViewport;
  final Future<void> Function({bool ignoreBusy}) writeRecoveryAutosave;
  final Future<void> Function(
    RenderSceneLoadResult result, {
    required String sourceLabel,
    bool resetProjectChanges,
  }) applyLoadResult;
  final void Function({
    required ViewerEngineSession session,
    required int generation,
    required String sourceLabel,
  }) scheduleStagedProjectLoading;
  final void Function({
    required ViewerEngineSession session,
    required int generation,
    required String sourceLabel,
  }) hydrateSecondaryScene;
  final void Function(VoidCallback fn) notifyState;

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
        setActiveSectionView(null);
        uiController.statusMessage = 'Reading $projectName...';
      });

      final sourceStat = await File(path).stat();
      final staged = LargeProjectLoadPolicy.shouldStage(
        sourceBytes: sourceStat.size,
      );
      setStagedProjectLoading(staged);
      setInteriorDetailsLoaded(false);
      final releaseActiveWorkspace =
          sourceStat.type == FileSystemEntityType.file &&
              sourceStat.size >= nativeFirstIfcThresholdBytes &&
              (getScene() != null || getEngineRepository() != null);
      if (releaseActiveWorkspace) {
        await writeRecoveryAutosave(ignoreBusy: true);
        notifyState(() {
          uiController.statusMessage = 'Freeing tablet memory for $projectName...';
          setScene(null);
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
      setCurrentProjectName(projectName);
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

      if (runtimeCachePath != null &&
          source.format.supportsNativeRuntimeCache &&
          source.format.id == 'ifc' &&
          viewportController.backend == RenderSceneViewportBackend.native) {
        _prepareImportedRuntimeCache(
          sourcePath: source.path,
          cachePath: runtimeCachePath,
          session: importedSession,
          generation: generation,
          sourceLabel: projectName,
        );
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
          uiController.statusMessage =
              '$sourceLabel · optimizing native 3D...';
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

        final semanticScene = getScene();
        if (semanticScene != null) {
          await viewportController.setActiveLevelId(getActiveLevelId());
          await viewportController.updateRenderScene(
            sceneForViewport(semanticScene),
            resetView: false,
            preserveNativeGeometry: true,
            syncCompatibilitySceneWithNativeGeometry:
                getProjectionMode() == RenderSceneProjectionMode.topDown,
            visibleKinds: getVisibleKinds(),
          );
          await viewportController.setProjectionMode(getProjectionMode());
          await viewportController.setOrbitProjectionStyle(
            getOrbitProjectionStyle(),
          );
          await viewportController.setDisplayStyle(getDisplayStyle());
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
