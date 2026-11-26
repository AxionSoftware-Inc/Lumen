import 'package:flutter/foundation.dart';

import '../../../app/settings/app_settings_model.dart';
import '../../../core/application/engine/viewer_engine_contracts.dart';
import '../../../core/application/engine/viewer_project_session.dart';
import '../../../core/application/render_scene/render_scene_models.dart';
import '../../../core/domain/units/project_unit_settings.dart';
import '../../viewer/application/scene_view_service.dart';
import '../../viewer/infrastructure/render_scene_source.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../application/import/large_project_load_policy.dart';
import '../application/project_lifecycle_service.dart';
import '../application/project_persistence_service.dart';
import '../application/project_session_controller.dart';

/// Coordinates loading bundled samples and creating residential/showcase
/// templates in the engine.
class ProjectSamplesCoordinator {
  const ProjectSamplesCoordinator({
    required this.uiController,
    required this.projectLifecycle,
    required this.projectPersistence,
    required this.projectSession,
    required this.sceneViews,
    required this.viewportController,
    required this.source,
    required this.preferEngineBackedBundledSample,
    required this.isMounted,
    required this.getSettings,
    required this.setProjectUnitSettings,
    required this.getEngineRepository,
    required this.isEngineBacked,
    required this.nextLoadGeneration,
    required this.getLoadGeneration,
    required this.setStagedProjectLoading,
    required this.setInteriorDetailsLoaded,
    required this.setActiveSectionView,
    required this.setCurrentProjectName,
    required this.setHasUserNamedProject,
    required this.compileNativeBimCacheIfSupported,
    required this.applyLoadResult,
    required this.scheduleStagedProjectLoading,
    required this.hydrateSecondaryScene,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final ProjectLifecycleService<ViewerEngineSession> projectLifecycle;
  final ProjectPersistenceService projectPersistence;
  final ProjectSessionController<ViewerEngineSession> projectSession;
  final SceneViewService sceneViews;
  final RenderSceneViewportController viewportController;
  final RenderSceneSource source;
  final bool preferEngineBackedBundledSample;
  final bool Function() isMounted;
  final ViewerAppSettings Function() getSettings;
  final void Function(ProjectUnitSettings settings) setProjectUnitSettings;
  final ViewerEngineSession? Function() getEngineRepository;
  final bool Function() isEngineBacked;
  final int Function() nextLoadGeneration;
  final int Function() getLoadGeneration;
  final void Function(bool staged) setStagedProjectLoading;
  final void Function(bool loaded) setInteriorDetailsLoaded;
  final void Function(RenderSceneSection? section) setActiveSectionView;
  final void Function(String name) setCurrentProjectName;
  final void Function(bool named) setHasUserNamedProject;
  final Future<String?> Function(ViewerEngineSession session)
      compileNativeBimCacheIfSupported;
  final Future<void> Function(
    RenderSceneLoadResult result, {
    required String sourceLabel,
    bool resetProjectChanges,
    bool nativeGeometryAlreadyLoaded,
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

  static const Map<String, int> _showcaseKinds = <String, int>{
    'modern3': 0,
    'glassTower9': 1,
    'glassCampus6x9': 2,
    'professionalHouse': 3,
    'town9': 4,
    'structuralFrame': 5,
    'structuralPlusWalls': 6,
    'megatown100x9': 7,
    'megacity100x90': 8,
  };

  static const Map<String, String> _templateLabels = <String, String>{
    'default3': '3-storey starter building',
    'tower9': '9-storey residential building',
    'campus6x9': 'Performance campus with ten 9-storey buildings',
    'town9': 'Arvela Meadow Town · residences, offices and green streets',
    'megatown100x9': 'Arvela Megatown · 100 buildings, 9 storeys',
    'megacity100x90': 'Arvela Megacity · 100 skyscrapers, 90 storeys',
    'modern3': 'Modern glass courtyard house with site landscape',
    'glassTower9': 'Modern glass residential tower with central core',
    'glassCampus6x9': 'Modern glass campus with six ordered buildings',
    'professionalHouse': 'Professional courtyard villa · 2 storey',
    'structuralFrame': 'Complete Structural Concrete Frame',
    'structuralPlusWalls': 'Structural Frame + Infill Walls',
  };

  Future<void> loadBundledSample() async {
    if (uiController.isBusy) return;
    nextLoadGeneration();
    setStagedProjectLoading(false);
    setInteriorDetailsLoaded(false);

    notifyState(() {
      uiController.isBusy = true;
      uiController.loadError = null;
      setActiveSectionView(null);
      uiController.statusMessage = 'Loading bundled RenderScene sample...';
    });

    try {
      final engineLoaded = preferEngineBackedBundledSample &&
          source is AssetRenderSceneSource &&
          await _tryLoadBundledEngineSample();
      if (engineLoaded) return;

      if (kReleaseMode && preferEngineBackedBundledSample) {
        throw StateError(
          'Production authoring requires the native C++ BIM engine. '
          'Fallback RenderScene is debug/demo only.',
        );
      }
      final result = await source.loadBundledSample();
      await applyLoadResult(
        result,
        sourceLabel: 'Sample model',
        resetProjectChanges: true,
      );
      if (!isEngineBacked()) {
        notifyState(() {
          uiController.engineLoadDiagnostic ??=
              'Engine-backed sample unavailable. Fallback render scene loaded.';
          uiController.statusMessage = uiController.engineLoadDiagnostic;
        });
      }
    } catch (error) {
      notifyState(() {
        uiController.loadError = error.toString();
        uiController.statusMessage = 'Failed to load bundled sample.';
        uiController.isBusy = false;
      });
    }
  }

  Future<void> createTemplate(String templateName) async {
    if (uiController.isBusy) return;
    nextLoadGeneration();
    final showcaseKind = _showcaseKinds[templateName];
    final buildingCount = templateName == 'campus6x9' ? 10 : 1;
    final storyCount = templateName == 'default3' ? 3 : 9;
    final label = _templateLabels[templateName] ?? templateName;

    setCurrentProjectName(label);
    setHasUserNamedProject(false);
    notifyState(() {
      uiController.isBusy = true;
      uiController.loadError = null;
      setActiveSectionView(null);
      uiController.statusMessage = 'Creating $label in the engine...';
    });

    try {
      final previousRepository = getEngineRepository();
      final launch = showcaseKind == null
          ? await projectLifecycle.createResidentialTemplate(
              existingSession: previousRepository,
              buildingCount: buildingCount,
              storyCount: storyCount,
            )
          : await projectLifecycle.createShowcaseTemplate(
              existingSession: previousRepository,
              templateKind: showcaseKind,
            );
      if (!isMounted()) {
        if (launch.createdSession) launch.session.dispose();
        return;
      }
      await _commitEngineLaunch(launch, sourceLabel: '$label template');
    } catch (error) {
      if (!isMounted()) return;
      notifyState(() {
        uiController.loadError = error.toString();
        uiController.statusMessage = '$label could not be created.';
        uiController.isBusy = false;
      });
    }
  }

  Future<bool> _tryLoadBundledEngineSample() async {
    try {
      final launch = await projectLifecycle.createResidentialTemplate(
        buildingCount: 1,
        storyCount: 3,
      );
      await _commitEngineLaunch(launch, sourceLabel: 'Layered house');
      return true;
    } catch (error) {
      projectSession.markUnavailable();
      uiController.engineLoadDiagnostic =
          'Engine-backed sample failed: $error';
      return false;
    }
  }

  Future<void> _commitEngineLaunch(
    ProjectSessionResult<ViewerEngineSession> launch, {
    required String sourceLabel,
  }) async {
    projectSession.activate(launch.session);
    final settings = getSettings();
    final isImperial =
        settings.lengthUnit == 'foot' || settings.lengthUnit == 'inch';
    await projectPersistence.setUnitSettings(
      system: isImperial ? 'imperial' : 'metric',
      length: settings.lengthUnit,
      angle: settings.angleUnit,
    );
    setProjectUnitSettings(
      ProjectUnitSettings(
        system: isImperial ? 'imperial' : 'metric',
        length: settings.lengthUnit,
        angle: settings.angleUnit,
      ),
    );
    final fastCachePath = await compileNativeBimCacheIfSupported(launch.session);
    var initialRenderScene = launch.renderScene;
    if (initialRenderScene == null || initialRenderScene.scene == null) {
      initialRenderScene = await sceneViews.refreshPrimary();
    }
    final staged = fastCachePath == null &&
        LargeProjectLoadPolicy.shouldStage(scene: initialRenderScene.scene);
    setStagedProjectLoading(staged);
    setInteriorDetailsLoaded(false);
    uiController.engineLoadDiagnostic = null;

    await applyLoadResult(
      initialRenderScene,
      sourceLabel: sourceLabel,
      resetProjectChanges: true,
      nativeGeometryAlreadyLoaded: fastCachePath != null,
    );

    final generation = getLoadGeneration();
    if (fastCachePath != null) {
      final sourceKey = 'session:${launch.session.hashCode}';
      final bridgeReady = await viewportController.waitForNativeBridge();
      if (bridgeReady && isMounted()) {
        await viewportController.prepareNativeBimCache(
          sourceIfcPath: sourceKey,
          cachePath: fastCachePath,
        );
      }
      hydrateSecondaryScene(
        session: launch.session,
        generation: generation,
        sourceLabel: sourceLabel,
      );
    } else if (staged) {
      scheduleStagedProjectLoading(
        session: launch.session,
        generation: generation,
        sourceLabel: sourceLabel,
      );
    } else {
      hydrateSecondaryScene(
        session: launch.session,
        generation: generation,
        sourceLabel: sourceLabel,
      );
    }
  }
}
