import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../../core/application/engine/viewer_project_session.dart';
import '../../../core/application/render_scene/render_scene_models.dart';
import '../../../core/domain/units/project_unit_settings.dart';
import '../../../core/infrastructure/storage/app_project_storage.dart';
import '../../viewer/application/scene_view_service.dart';
import '../../viewer/domain/view/view_configuration.dart';
import '../../viewer/infrastructure/render_scene_source.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../viewer/presentation/workspace/workspace_session_state.dart';
import '../application/import/large_project_load_policy.dart';
import '../application/project_lifecycle_service.dart';
import '../application/project_persistence_service.dart';
import '../application/project_session_controller.dart';
import 'project_workspace_bridge.dart';

/// Coordinates loading bundled samples and creating residential/showcase
/// templates in the engine.
class ProjectSamplesCoordinator {
  const ProjectSamplesCoordinator({
    required this.bridge,
    required this.hub,
  });

  final ProjectWorkspaceBridge bridge;
  final ProjectCoordinatorHub hub;

  ViewerWorkspaceUiController get uiController => bridge.uiController;
  WorkspaceSessionState get sessionState => bridge.sessionState;
  ProjectLifecycleService<ViewerEngineSession> get projectLifecycle =>
      bridge.projectLifecycle;
  ProjectPersistenceService get projectPersistence => bridge.projectPersistence;
  ProjectSessionController<ViewerEngineSession> get projectSession =>
      bridge.projectSession;
  SceneViewService get sceneViews => bridge.sceneViews;
  RenderSceneViewportController get viewportController =>
      bridge.viewportController;
  RenderSceneSource get source => bridge.getWidget().source;
  bool get preferEngineBackedBundledSample =>
      bridge.getWidget().preferEngineBackedBundledSample;
  bool Function() get isMounted => bridge.isMounted;
  void setProjectUnitSettings(ProjectUnitSettings settings) =>
      bridge.sessionState.units = settings;
  ViewerEngineSession? getEngineRepository() => bridge.engineRepository;
  bool isEngineBacked() => bridge.isEngineBacked;
  int nextLoadGeneration() => ++bridge.sessionState.sceneLoadGeneration;
  int getLoadGeneration() => bridge.sessionState.sceneLoadGeneration;
  Future<String?> compileNativeBimCacheIfSupported(
    ViewerEngineSession session,
  ) =>
      hub.stagedLoading.compileNativeBimCacheIfSupported(session);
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
    sessionState.stagedProjectLoading = false;
    sessionState.interiorDetailsLoaded = false;

    notifyState(() {
      uiController.isBusy = true;
      uiController.loadError = null;
      sessionState.activeSectionView = null;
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

    sessionState.currentProjectName = label;
    sessionState.hasUserNamedProject = false;
    notifyState(() {
      uiController.isBusy = true;
      uiController.loadError = null;
      sessionState.activeSectionView = null;
      uiController.statusMessage = 'Creating $label in the engine...';
    });

    try {
      if (templateName == 'default3') {
        try {
          final directory = await AppProjectStorage.projectDirectory();
          final defaultFile = File(
            '${directory.path}${Platform.pathSeparator}Snowdon Towers Sample Architectural.tbe.bin',
          );
          if (defaultFile.existsSync()) {
            final launch = await projectLifecycle.loadJson(
              projectName: 'Snowdon Towers Sample Architectural',
              json: '',
              sourcePath: defaultFile.path,
            );
            if (!isMounted()) {
              if (launch.createdSession) launch.session.dispose();
              return;
            }
            await _commitEngineLaunch(launch, sourceLabel: 'Snowdon Towers (Default)');
            return;
          }
        } catch (_) {
          // Fall back to residential template generation below
        }
      }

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
    final settings = sessionState.settings;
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
    sessionState.stagedProjectLoading = staged;
    sessionState.interiorDetailsLoaded = false;
    uiController.engineLoadDiagnostic = null;

    await applyLoadResult(
      initialRenderScene,
      sourceLabel: sourceLabel,
      resetProjectChanges: true,
      nativeGeometryAlreadyLoaded: fastCachePath != null,
    );

    final generation = getLoadGeneration();
    if (fastCachePath != null) {
      if (sessionState.projectionMode != RenderSceneProjectionMode.topDown) {
        launch.session.setFullSceneRenderScopePreference(true);
      }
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
