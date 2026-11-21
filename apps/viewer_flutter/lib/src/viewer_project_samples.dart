part of 'viewer_app.dart';

extension _ViewerProjectSamples on _ViewerHomePageState {
  Future<void> _loadBundledSample() async {
    if (_isBusy) {
      return;
    }
    ++_sceneLoadGeneration;
    _stagedProjectLoading = false;
    _interiorDetailsLoaded = false;

    _updateViewportState(() {
      _isBusy = true;
      _loadError = null;
      _activeSectionView = null;
      _statusMessage = 'Loading bundled RenderScene sample...';
    });

    try {
      final engineLoaded = widget.preferEngineBackedBundledSample &&
          widget.source is AssetRenderSceneSource &&
          await _tryLoadBundledEngineSample();
      if (engineLoaded) {
        return;
      }
      if (kReleaseMode && widget.preferEngineBackedBundledSample) {
        throw StateError(
          'Production authoring requires the native C++ BIM engine. '
          'Fallback RenderScene is debug/demo only.',
        );
      }
      final result = await widget.source.loadBundledSample();
      await _applyLoadResult(
        result,
        sourceLabel: 'Sample model',
        resetProjectChanges: true,
      );
      if (!_engineBackedMode) {
        _updateViewportState(() {
          _engineLoadDiagnostic ??=
              'Engine-backed sample unavailable. Fallback render scene loaded.';
          _statusMessage = _engineLoadDiagnostic;
        });
      }
    } catch (error) {
      _updateViewportState(() {
        _loadError = error.toString();
        _statusMessage = 'Failed to load bundled sample.';
        _isBusy = false;
      });
    }
  }


  Future<void> _createResidentialTemplate(
    _ResidentialTemplateKind template,
  ) async {
    if (_isBusy) return;
    ++_sceneLoadGeneration;
    final showcaseKind = switch (template) {
      _ResidentialTemplateKind.modern3 => 0,
      _ResidentialTemplateKind.glassTower9 => 1,
      _ResidentialTemplateKind.glassCampus6x9 => 2,
      _ResidentialTemplateKind.professionalHouse => 3,
      _ResidentialTemplateKind.town9 => 4,
      _ResidentialTemplateKind.structuralFrame => 5,
      _ResidentialTemplateKind.structuralPlusWalls => 6,
      _ResidentialTemplateKind.megatown100x9 => 7,
      _ResidentialTemplateKind.megacity100x90 => 8,
      _ => null,
    };
    final buildingCount =
        template == _ResidentialTemplateKind.campus6x9 ? 10 : 1;
    final storyCount = template == _ResidentialTemplateKind.default3 ? 3 : 9;
    final label = switch (template) {
      _ResidentialTemplateKind.default3 => '3-storey starter building',
      _ResidentialTemplateKind.tower9 => '9-storey residential building',
      _ResidentialTemplateKind.campus6x9 =>
        'Performance campus with ten 9-storey buildings',
      _ResidentialTemplateKind.town9 =>
        'Arvela Meadow Town · residences, offices and green streets',
      _ResidentialTemplateKind.megatown100x9 =>
        'Arvela Megatown · 100 buildings, 9 storeys',
      _ResidentialTemplateKind.megacity100x90 =>
        'Arvela Megacity · 100 skyscrapers, 90 storeys',
      _ResidentialTemplateKind.modern3 =>
        'Modern glass courtyard house with site landscape',
      _ResidentialTemplateKind.glassTower9 =>
        'Modern glass residential tower with central core',
      _ResidentialTemplateKind.glassCampus6x9 =>
        'Modern glass campus with six ordered buildings',
      _ResidentialTemplateKind.professionalHouse =>
        'Professional courtyard villa · 2 storey',
      _ResidentialTemplateKind.structuralFrame =>
        'Complete Structural Concrete Frame',
      _ResidentialTemplateKind.structuralPlusWalls =>
        'Structural Frame + Infill Walls',
    };
    _currentProjectName = label;
    _hasUserNamedProject = false;
    _updateViewportState(() {
      _isBusy = true;
      _loadError = null;
      _activeSectionView = null;
      _statusMessage = 'Creating $label in the engine...';
    });

    try {
      final previousRepository = _engineRepository;
      final launch = showcaseKind == null
          ? await _projectLifecycle.createResidentialTemplate(
              existingSession: previousRepository,
              buildingCount: buildingCount,
              storyCount: storyCount,
            )
          : await _projectLifecycle.createShowcaseTemplate(
              existingSession: previousRepository,
              templateKind: showcaseKind,
            );
      if (!mounted) {
        if (launch.createdSession) launch.session.dispose();
        return;
      }
      _projectSession.activate(launch.session);
      final isImperial =
          _settings.lengthUnit == 'foot' || _settings.lengthUnit == 'inch';
      await _projectPersistence.setUnitSettings(
        system: isImperial ? 'imperial' : 'metric',
        length: _settings.lengthUnit,
        angle: _settings.angleUnit,
      );
      _projectUnitSettings = ProjectUnitSettings(
        system: isImperial ? 'imperial' : 'metric',
        length: _settings.lengthUnit,
        angle: _settings.angleUnit,
      );
      final fastCachePath = await _compileNativeBimCacheIfSupported(launch.session);
      var initialRenderScene = launch.renderScene;
      if (initialRenderScene == null || initialRenderScene.scene == null) {
        initialRenderScene = await _sceneViews.refreshPrimary();
      }
      _stagedProjectLoading = fastCachePath == null && LargeProjectLoadPolicy.shouldStage(
        scene: initialRenderScene.scene,
      );
      _interiorDetailsLoaded = false;
      _engineLoadDiagnostic = null;
      await _applyLoadResult(
        initialRenderScene,
        sourceLabel: '$label template',
        resetProjectChanges: true,
        nativeGeometryAlreadyLoaded: fastCachePath != null,
      );
      if (fastCachePath != null) {
        final sourceKey = 'session:${launch.session.hashCode}';
        final bridgeReady = await _viewportController.waitForNativeBridge();
        if (bridgeReady && mounted) {
          await _viewportController.prepareNativeBimCache(
            sourceIfcPath: sourceKey,
            cachePath: fastCachePath,
          );
        }
        _hydrateSecondaryScene(
          session: launch.session,
          generation: _sceneLoadGeneration,
          sourceLabel: '$label template',
        );
      } else if (_stagedProjectLoading) {
        _scheduleStagedProjectLoading(
          session: launch.session,
          generation: _sceneLoadGeneration,
          sourceLabel: '$label template',
        );
      } else {
        _hydrateSecondaryScene(
          session: launch.session,
          generation: _sceneLoadGeneration,
          sourceLabel: '$label template',
        );
      }
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _loadError = error.toString();
        _statusMessage = '$label could not be created.';
        _isBusy = false;
      });
    }
  }

  Future<bool> _tryLoadBundledEngineSample() async {
    try {
      final launch = await _projectLifecycle.createResidentialTemplate(
        buildingCount: 1,
        storyCount: 3,
      );
      _projectSession.activate(launch.session);
      final isImperial =
          _settings.lengthUnit == 'foot' || _settings.lengthUnit == 'inch';
      await _projectPersistence.setUnitSettings(
        system: isImperial ? 'imperial' : 'metric',
        length: _settings.lengthUnit,
        angle: _settings.angleUnit,
      );
      _projectUnitSettings = ProjectUnitSettings(
        system: isImperial ? 'imperial' : 'metric',
        length: _settings.lengthUnit,
        angle: _settings.angleUnit,
      );
      final fastCachePath = await _compileNativeBimCacheIfSupported(launch.session);
      var initialRenderScene = launch.renderScene;
      if (initialRenderScene == null || initialRenderScene.scene == null) {
        initialRenderScene = await _sceneViews.refreshPrimary();
      }
      _stagedProjectLoading = fastCachePath == null && LargeProjectLoadPolicy.shouldStage(
        scene: initialRenderScene.scene,
      );
      _interiorDetailsLoaded = false;
      _engineLoadDiagnostic = null;
      await _applyLoadResult(
        initialRenderScene,
        sourceLabel: 'Layered house',
        resetProjectChanges: true,
        nativeGeometryAlreadyLoaded: fastCachePath != null,
      );
      if (fastCachePath != null) {
        final sourceKey = 'session:${launch.session.hashCode}';
        final bridgeReady = await _viewportController.waitForNativeBridge();
        if (bridgeReady && mounted) {
          await _viewportController.prepareNativeBimCache(
            sourceIfcPath: sourceKey,
            cachePath: fastCachePath,
          );
        }
        _hydrateSecondaryScene(
          session: launch.session,
          generation: _sceneLoadGeneration,
          sourceLabel: 'Layered house',
        );
      } else if (_stagedProjectLoading) {
        _scheduleStagedProjectLoading(
          session: launch.session,
          generation: _sceneLoadGeneration,
          sourceLabel: 'Layered house',
        );
      } else {
        _hydrateSecondaryScene(
          session: launch.session,
          generation: _sceneLoadGeneration,
          sourceLabel: 'Layered house',
        );
      }
      return true;
    } catch (error) {
      _projectSession.markUnavailable();
      _engineLoadDiagnostic = 'Engine-backed sample failed: $error';
      return false;
    }
  }

}
