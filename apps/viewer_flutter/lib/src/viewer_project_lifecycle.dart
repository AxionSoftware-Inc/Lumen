// ignore_for_file: unused_element, unused_element_parameter

part of 'viewer_app.dart';

// Above this size, an IFC is opened through the native-first import path.
// The threshold only chooses a transfer strategy: source geometry remains
// authoritative and is never simplified or rewritten.
const int _nativeFirstIfcThresholdBytes =
    IfcImportPolicy.nativeFirstThresholdBytes;

extension _ViewerProjectLifecycle on _ViewerHomePageState {
  Future<void> _startInitialLoad() async {
    await _restoreSavedInitialView();
    if (!mounted) return;

    final initialTemplate = widget.initialTemplate;
    final initialIfcPath = widget.initialIfcPath;
    final initialProjectJson = widget.initialProjectJson;
    if (widget.initialBlankProject) {
      unawaited(_createBlankProject());
    } else if (initialTemplate != null) {
      unawaited(
        _createResidentialTemplate(_residentialTemplateKind(initialTemplate)),
      );
    } else if (initialIfcPath != null) {
      unawaited(
        _loadIfcPath(
          initialIfcPath,
          projectName: widget.initialProjectName ?? 'IFC sample project',
        ),
      );
    } else if (initialProjectJson != null) {
      unawaited(
        _loadProjectJson(
          initialProjectJson,
          projectName: widget.initialProjectName ?? 'Opened project',
          sourcePath: widget.initialProjectPath,
        ),
      );
    } else {
      unawaited(_loadBundledSample());
    }
  }

  Future<void> _restoreSavedInitialView() async {
    final repository = widget.projectPreviewRepository;
    final projectKey = widget.projectPreviewKey?.trim();
    if (repository == null || projectKey == null || projectKey.isEmpty) return;
    try {
      final previews = await repository.load();
      _restoredInitialView = _viewFromStartScreenPreview(previews[projectKey]);
    } catch (_) {
      // A missing/corrupt UX cache must never delay or prevent project entry.
      _restoredInitialView = null;
    }
  }

  OpenedViewTab? _viewFromStartScreenPreview(
    StartScreenProjectPreview? preview,
  ) {
    if (preview == null) return null;
    final kindName = preview.viewKind;
    OpenedViewKind? kind;
    if (kindName != null) {
      for (final value in OpenedViewKind.values) {
        if (value.name == kindName) {
          kind = value;
          break;
        }
      }
    }
    if (kind == null) return null;

    RenderSceneProjectionMode? projection;
    final projectionName = preview.viewProjectionMode;
    if (projectionName != null) {
      for (final value in RenderSceneProjectionMode.values) {
        if (value.name == projectionName) {
          projection = value;
          break;
        }
      }
    }

    switch (kind) {
      case OpenedViewKind.threeD:
        return OpenedViewTab(
          id: ViewWorkspaceStore.threeDViewId,
          label: '3D View',
          kind: OpenedViewKind.threeD,
          projectionMode: RenderSceneProjectionMode.isometric,
        );
      case OpenedViewKind.floorPlan:
        final levelId = preview.viewLevelId;
        if (levelId == null) return null;
        return OpenedViewTab(
          id: ViewWorkspaceStore.floorPlanId(levelId),
          label: preview.viewLabel.trim().isEmpty
              ? 'Level $levelId plan'
              : preview.viewLabel.trim(),
          kind: OpenedViewKind.floorPlan,
          projectionMode: RenderSceneProjectionMode.topDown,
          levelId: levelId,
        );
      case OpenedViewKind.elevation:
        if (projection == null ||
            projection == RenderSceneProjectionMode.topDown ||
            projection == RenderSceneProjectionMode.isometric) {
          return null;
        }
        final id = preview.viewId?.trim();
        return OpenedViewTab(
          id: id == null || id.isEmpty ? 'elevation-${projection.name}' : id,
          label: preview.viewLabel.trim().isEmpty
              ? projection.shortLabel
              : preview.viewLabel.trim(),
          kind: OpenedViewKind.elevation,
          projectionMode: projection,
        );
      case OpenedViewKind.section:
      case OpenedViewKind.sheet:
      case OpenedViewKind.schedule:
        // These views require project-owned descriptors that are not part of
        // the compact start-screen preference. Fall back to the first plan.
        return null;
    }
  }

  Future<void> _createBlankProject() async {
    if (_isBusy) return;
    ++_sceneLoadGeneration;
    _stagedProjectLoading = false;
    _interiorDetailsLoaded = false;
    _currentProjectName = 'New Project';
    _updateViewportState(() {
      _isBusy = true;
      _loadError = null;
      _activeSectionView = null;
      _statusMessage = 'Creating a new project...';
    });
    try {
      final launch = await _projectLifecycle.createBlankProject(
        existingSession: _engineRepository,
        projectName: 'New Project',
      );
      if (!mounted) {
        if (launch.createdSession) launch.session.dispose();
        return;
      }
      _stagedProjectLoading = false;
      _interiorDetailsLoaded = false;
      _projectSession.activate(launch.session);
      _engineLoadDiagnostic = null;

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

      await _applyLoadResult(
        launch.renderScene!,
        sourceLabel: 'New Project',
        resetProjectChanges: true,
      );
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _loadError = error.toString();
        _statusMessage = 'New project could not be created.';
        _isBusy = false;
      });
    }
  }

  void _onViewportChanged() {
    final selectedIds = _viewportController.selectedElementIds.toList()..sort();
    final nextSignature = <String>[
      selectedIds.join(','),
      _viewportController.activeElementId ?? '',
      _viewportController.selectedLevelId?.toString() ?? '',
      _viewportController.highlightedElementId ?? '',
      _viewportController.nativeBridgeError ?? '',
    ].join('\u001f');
    if (_lastViewportUiSignature == nextSignature) return;
    _lastViewportUiSignature = nextSignature;
    if (mounted) {
      _updateViewportState(() {
        final bridgeError = _viewportController.nativeBridgeError;
        if (bridgeError != null) {
          _engineLoadDiagnostic = bridgeError;
          _statusMessage = 'Flutter viewport fallback is active.';
        }
      });
    }
  }

  void _onStyleControllerChanged() {
    if (!_projectionMode.is3D) return;
    if (_styleController.isEnabled) {
      final targetStyle = switch (_styleController.options.mode) {
        ArchitecturalRenderMode.clay => RenderSceneDisplayStyle.solid,
        ArchitecturalRenderMode.shadedWithEdges =>
          RenderSceneDisplayStyle.shaded,
        ArchitecturalRenderMode.hiddenLine => RenderSceneDisplayStyle.wireframe,
      };
      if (_displayStyle != targetStyle) {
        unawaited(_setDisplayStyle(targetStyle));
      }
    }
  }

  void _onSelectionChangedForWorkspace() {
    if (!mounted) return;
    if (_selectionController.isEmpty) {
      if (_showSidePanel &&
          _sidePanelTab != WorkspaceSidePanelTab.projectBrowser) {
        _updateViewportState(() {
          _showSidePanel = true;
          _sidePanelTab = WorkspaceSidePanelTab.projectBrowser;
        });
      }
      return;
    }
    if (_showSidePanel && _sidePanelTab == WorkspaceSidePanelTab.inspector) {
      return;
    }

    // Native object taps update the shared SelectionController directly. Keep
    // the Revit-style workflow consistent with Flutter-side level/object taps:
    // a new selection opens Properties, while the user can still switch back
    // to Project Browser afterward without being pulled away on rebuilds.
    _updateViewportState(() {
      _showSidePanel = true;
      _sidePanelTab = WorkspaceSidePanelTab.inspector;
    });
  }

  void _onSheetWorkspaceChanged() {
    if (mounted) _updateViewportState(() {});
  }

  Future<void> _handleEscapePressed() async {
    if (_sheetWorkspace.activeSheet != null) {
      _closeActiveSheet();
      return;
    }
    final hasDraft = _wallTool.hasStart ||
        _levelTool.hasDraft ||
        _draftWallStart != null ||
        _draftWallEnd != null ||
        _draftSurfaceStart != null ||
        _draftSurfaceEnd != null ||
        _draftSurfaceWallIds.isNotEmpty ||
        _draftHostWall != null ||
        _viewportController.draftOpening != null ||
        _viewportController.draftSurface != null;

    if (hasDraft) {
      await _cancelDraft();
      return;
    }

    if (_interactionMode != RenderSceneInteractionMode.select) {
      await _setInteractionMode(RenderSceneInteractionMode.select);
      return;
    }

    if (_viewportController.selectedElementId != null) {
      await _clearSelection();
    }
  }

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

  Future<void> _loadProjectJson(
    String json, {
    required String projectName,
    String? sourcePath,
  }) async {
    if (_isBusy) return;
    final generation = ++_sceneLoadGeneration;
    _stagedProjectLoading = LargeProjectLoadPolicy.shouldStage(
      sourceBytes: json.length,
    );
    _interiorDetailsLoaded = false;
    _currentProjectName = projectName;
    _updateViewportState(() {
      _isBusy = true;
      _loadError = null;
      _activeSectionView = null;
      _statusMessage = 'Opening $projectName...';
    });

    try {
      final launch = await _projectLifecycle.loadJson(
        projectName: projectName,
        json: json,
        sourcePath: sourcePath,
      );
      if (!mounted) {
        launch.session.dispose();
        return;
      }
      _projectSession.activate(launch.session);
      _engineLoadDiagnostic = null;
      final fastCachePath = await _compileNativeBimCacheIfSupported(launch.session);
      final result = await _sceneViews.refreshPrimary();
      _stagedProjectLoading = fastCachePath == null && LargeProjectLoadPolicy.shouldStage(
        scene: result.scene,
      );
      await _applyLoadResult(
        result,
        sourceLabel: projectName,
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
          generation: generation,
          sourceLabel: projectName,
        );
      } else if (_stagedProjectLoading) {
        _scheduleStagedProjectLoading(
          session: launch.session,
          generation: generation,
          sourceLabel: projectName,
        );
      } else {
        _hydrateSecondaryScene(
          session: launch.session,
          generation: generation,
          sourceLabel: projectName,
        );
      }
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _loadError = error.toString();
        _statusMessage = 'Could not open the project.';
        _isBusy = false;
      });
    }
  }

  void _hydrateSecondaryScene({
    required ViewerEngineSession session,
    required int generation,
    required String sourceLabel,
  }) {
    final expectedSceneDataRevision = _sceneDataRevision;
    unawaited(() async {
      // Give the platform view one event turn to paint the primary scene
      // before serializing the heavier secondary scene.
      await Future<void>.delayed(Duration.zero);
      if (!mounted ||
          generation != _sceneLoadGeneration ||
          !identical(_projectSession.session, session) ||
          expectedSceneDataRevision != _sceneDataRevision) {
        return;
      }
      _updateViewportState(() {
        _statusMessage = '$sourceLabel · loading details...';
      });
      try {
        final result = _projectionMode == RenderSceneProjectionMode.topDown
            ? await _sceneViews.refresh()
            : await _sceneViews.setFullSceneRenderScope(true);
        if (!mounted ||
            generation != _sceneLoadGeneration ||
            !identical(_projectSession.session, session) ||
            expectedSceneDataRevision != _sceneDataRevision) {
          return;
        }
        // Detail hydration shares the same presentation lane as authoring
        // commits. A late read may finish after a wall/opening edit, but it
        // can no longer overwrite the newer scene or viewport state.
        await _sceneCommitQueue.run(
          () => _applyLoadResult(
            result,
            sourceLabel: '$sourceLabel · details',
            preserveViewport: true,
            expectedSceneDataRevision: expectedSceneDataRevision,
          ),
        );
      } catch (error) {
        if (!mounted ||
            generation != _sceneLoadGeneration ||
            !identical(_projectSession.session, session)) {
          return;
        }
        _updateViewportState(() {
          _engineLoadDiagnostic = 'Secondary details deferred: $error';
          _statusMessage = '$sourceLabel · core scene ready';
        });
      }
    }());
  }

  Future<String?> _compileNativeBimCacheIfSupported(ViewerEngineSession session) async {
    if (session is! ViewerBimRuntimeCacheGateway ||
        _viewportController.backend != RenderSceneViewportBackend.native) {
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

  void _scheduleStagedProjectLoading({
    required ViewerEngineSession session,
    required int generation,
    required String sourceLabel,
  }) {
    final expectedSceneDataRevision = _sceneDataRevision;
    unawaited(() async {
      // Let the structural scene reach the first frame before asking the
      // engine for the nearby opening stage. This is deliberately short: the
      // user sees walls/core immediately, then doors/windows arrive without a
      // second large document snapshot.
      await Future<void>.delayed(const Duration(milliseconds: 220));
      if (!_canCommitStagedLoad(
        session: session,
        generation: generation,
        expectedSceneDataRevision: expectedSceneDataRevision,
      )) {
        return;
      }
      // If the active view is 3D or an elevation, hydrate the full building
      // scene in the background so all storeys and details appear without
      // blocking the initial fast frame.
      if (_projectionMode != RenderSceneProjectionMode.topDown) {
        final alreadyFullPrimary =
            _scene?.source.contains('full primary') ?? false;
        if (!alreadyFullPrimary) {
          try {
            if (session is ViewerBimRuntimeCacheGateway &&
                _viewportController.backend == RenderSceneViewportBackend.native) {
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

                await (session as ViewerBimRuntimeCacheGateway)
                    .compileBimRuntimeCache(
                  sourceIfcPath: sourceKey,
                  cachePath: cachePath,
                );

                final bridgeReady =
                    await _viewportController.waitForNativeBridge();
                if (bridgeReady && mounted) {
                  final payload = await _viewportController.prepareNativeBimCache(
                    sourceIfcPath: sourceKey,
                    cachePath: cachePath,
                  );
                  if (payload != null && _scene != null && mounted) {
                    await _viewportController.setActiveLevelId(_activeLevelId);
                    await _viewportController.updateRenderScene(
                      _sceneForViewport(_scene!),
                      preserveNativeGeometry: true,
                    );
                    return;
                  }
                }
              } catch (_) {
                // Graceful fallback to standard full primary query below.
              }
            }

            final fullPrimary = await _sceneViews.refreshFullPrimary();
            if (!_canCommitStagedLoad(
                  session: session,
                  generation: generation,
                  expectedSceneDataRevision: expectedSceneDataRevision,
                )) {
              return;
            }
            await _sceneCommitQueue.run(
              () => _applyLoadResult(
                fullPrimary,
                sourceLabel: '$sourceLabel · structural envelope',
                preserveViewport: true,
                expectedSceneDataRevision: expectedSceneDataRevision,
              ),
            );
          } catch (_) {}
        }

        if (!_canCommitStagedLoad(
          session: session,
          generation: generation,
          expectedSceneDataRevision: expectedSceneDataRevision,
        )) {
          return;
        }
        return;
      }

      try {
        final existingScene = _scene;
        final alreadyHasOpenings = existingScene != null &&
            existingScene.kindCounts.keys.any(
              LargeProjectLoadPolicy.openingKinds.contains,
            );
        if (!alreadyHasOpenings) {
          final result = await _sceneViews.refreshOpenings();
          if (!_canCommitStagedLoad(
                session: session,
                generation: generation,
                expectedSceneDataRevision: expectedSceneDataRevision,
              )) {
            return;
          }
          await _sceneCommitQueue.run(
            () => _applyLoadResult(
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
        final scene = _scene;
        if (scene == null) return;
        final openingKinds = LargeProjectLoadPolicy.openingKindsFor(
          scene,
          _visibleKinds,
        );
        _updateViewportState(() {
          _visibleKinds = openingKinds;
          _statusMessage = '$sourceLabel · walls and openings ready';
        });
        await _viewportController.setVisibleKinds(openingKinds);
      } catch (error) {
        if (!_canCommitStagedLoad(
          session: session,
          generation: generation,
          expectedSceneDataRevision: expectedSceneDataRevision,
        )) {
          return;
        }
        _updateViewportState(() {
          _engineLoadDiagnostic = 'Opening stage deferred: $error';
          _statusMessage = '$sourceLabel · core scene ready';
        });
      }
    }());
  }

  bool _canCommitStagedLoad({
    required ViewerEngineSession session,
    required int generation,
    required int expectedSceneDataRevision,
  }) {
    return mounted &&
        generation == _sceneLoadGeneration &&
        expectedSceneDataRevision == _sceneDataRevision &&
        identical(_projectSession.session, session);
  }

  Future<void> _loadInteriorProjectDetails({bool background = false}) async {
    if (!_hasDeferredProjectDetails || (!background && _isBusy) || !mounted) return;
    final session = _projectSession.session;
    if (session == null || !_engineBackedMode) return;
    final generation = _sceneLoadGeneration;
    final expectedSceneDataRevision = _sceneDataRevision;
    _updateViewportState(() {
      if (!background) _isBusy = true;
      _loadError = null;
      _statusMessage = 'Loading interior elements and families...';
    });
    try {
      // A detail request intentionally expands the engine scope to the full
      // building. It is the only path that pays for room/family/decor/stair
      // geometry during startup.
      final result = await _sceneViews.setFullSceneRenderScope(true);
      if (!_canCommitStagedLoad(
        session: session,
        generation: generation,
        expectedSceneDataRevision: expectedSceneDataRevision,
      )) {
        return;
      }
      await _applyLoadResult(
        result,
        sourceLabel: 'Interior details',
        preserveViewport: true,
        expectedSceneDataRevision: expectedSceneDataRevision,
      );
      final scene = _scene;
      if (scene == null ||
          !_canCommitStagedLoad(
            session: session,
            generation: generation,
            expectedSceneDataRevision: expectedSceneDataRevision,
          )) {
        return;
      }
      _updateViewportState(() {
        _isBusy = false;
        _interiorDetailsLoaded = true;
        final detailKinds = _usesProjectionDefaultVisibility
            ? _defaultVisibleKindsForProjection(scene)
            : _sanitizeVisibleKinds(
                visibleKinds: _visibleKinds,
                scene: _sceneForViewport(scene),
              );
        _visibleKinds = _ensurePlanCoreVisibility(detailKinds, scene);
        _statusMessage = 'Interior elements and families ready';
      });
      await _viewportController.setVisibleKinds(_visibleKinds);
    } catch (error) {
      if (!mounted || generation != _sceneLoadGeneration) return;
      _updateViewportState(() {
        _isBusy = false;
        _loadError = error.toString();
        _statusMessage = 'Interior details could not be loaded.';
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

  Future<void> _reloadCurrentScene() async {
    if (_engineBackedMode && _engineRepository != null) {
      ++_sceneLoadGeneration;
      _updateViewportState(() {
        _isBusy = true;
        _loadError = null;
        _statusMessage = _activeSectionView == null
            ? 'Refreshing engine-backed scene...'
            : 'Refreshing ${_activeSectionView!.name}...';
      });
      try {
        final activeSection = _activeSectionView;
        if (activeSection != null) {
          final result = await _sceneViews.setFullSceneRenderScope(true);
          await _activateSectionView(activeSection, result);
        } else {
          final result = await _sceneViews.refresh();
          await _applyLoadResult(
            result,
            sourceLabel: 'Current project',
          );
        }
      } catch (error) {
        _updateViewportState(() {
          _loadError = error.toString();
          _statusMessage = 'Failed to refresh engine-backed scene.';
          _isBusy = false;
        });
      }
      return;
    }
    await _loadBundledSample();
  }

  Future<void> _applyLoadResult(
    RenderSceneLoadResult result, {
    required String sourceLabel,
    bool resetProjectChanges = false,
    bool nativeGeometryAlreadyLoaded = false,
    bool preserveViewport = false,
    int? expectedSceneDataRevision,
  }) async {
    if (expectedSceneDataRevision != null &&
        expectedSceneDataRevision != _sceneDataRevision) {
      return;
    }
    if (!preserveViewport) {
      ++_sceneDataRevision;
    }
    final rawScene = result.scene;
    final scene = rawScene == null
        ? null
        : nativeGeometryAlreadyLoaded || _engineBackedMode
            ? rawScene
            : RenderSceneEditor.normalizeSceneGeometry(rawScene);
    _viewWorkspace.clearSheetCache();
    final resetViewWorkspace = resetProjectChanges && !preserveViewport;

    _updateViewportState(() {
      // A deferred detail query is best-effort. If it fails, keep the
      // already interactive primary scene instead of blanking the viewport.
      if (scene != null || !preserveViewport) {
        _scene = scene;
      }
      if (resetProjectChanges) {
        _projectHasChanges = false;
      }
      if (scene == null && preserveViewport) {
        _engineLoadDiagnostic =
            result.errors.isNotEmpty ? result.errors.join('\n') : null;
        _loadError = null;
        _statusMessage = '$sourceLabel · core scene ready';
      } else {
        _loadError = result.errors.isNotEmpty ? result.errors.join('\n') : null;
        _statusMessage = scene == null
            ? 'RenderScene load failed.'
            : '$sourceLabel · ${scene.objectCount} objects';
      }
      _isBusy = false;

      if (scene != null) {
        if (resetViewWorkspace) {
          // Project entry is the single boundary that owns default view
          // state. Authoring refreshes, undo/redo, and detail hydration keep
          // the user's opened tabs and camera mode intact.
          _viewWorkspace.resetForScene(
            scene,
            preferredView: _restoredInitialView,
          );
          _restoredInitialView = null;
          _activeViewTabId = _viewWorkspace.activeTabId;
          _projectionMode =
              _openedViewTabById(_activeViewTabId ?? '')?.projectionMode ??
                  RenderSceneProjectionMode.topDown;
          _usesProjectionDefaultVisibility = true;
          _usesProjectionDefaultDisplayStyle = true;
        }
        if (_usesProjectionDefaultDisplayStyle) {
          _displayStyle = _defaultDisplayStyleForProjection();
        }
        _activeLevelId = _resolveInitialLevelId(
          scene,
          // A new project gets a clean view context. Existing scene refreshes
          // retain the user's current level, including after an edit or
          // undo/redo.
          preferred: resetViewWorkspace
              ? _viewWorkspace.activeTab?.levelId
              : _activeLevelId,
        );
        final activeLevel = scene.levelById(_activeLevelId) ??
            (scene.levels.isNotEmpty ? scene.levels.first : null);
        _draftFloorTopElevationMeters = activeLevel?.elevationMeters ?? 0.0;
        _draftSurfaceHeightMeters = activeLevel?.defaultWallHeightMeters ??
            _ViewerHomePageState._defaultWallHeightMeters;
        if (_usesProjectionDefaultVisibility || _visibleKinds.isEmpty) {
          _visibleKinds = _defaultVisibleKindsForProjection(scene);
          _usesProjectionDefaultVisibility = true;
        } else {
          _visibleKinds = _sanitizeVisibleKinds(
            visibleKinds: _visibleKinds,
            scene: _sceneForViewport(scene),
          );
        }
        _visibleKinds = _ensurePlanCoreVisibility(_visibleKinds, scene);
      }
    });

    if (scene == null) {
      if (!preserveViewport) {
        await _viewportController.clearScene();
      }
      await _refreshHistoryState();
      await _refreshProjectUnitSettings();
      return;
    }

    await _viewportController.setActiveLevelId(_activeLevelId);
    if (preserveViewport || nativeGeometryAlreadyLoaded) {
      await _viewportController.setProjectionMode(_projectionMode);
    }
    await _viewportController.setOrbitProjectionStyle(_orbitProjectionStyle);
    await _viewportController.setDisplayStyle(_displayStyle);
    if (!preserveViewport) {
      _interactionMode = RenderSceneInteractionMode.select;
      await _viewportController.setInteractionMode(_interactionMode);
      _viewportController.clearDraft();
    }

    if (nativeGeometryAlreadyLoaded) {
      await _viewportController.loadNativeSceneSummary(
        _sceneForViewport(scene),
        visibleKinds: _visibleKinds,
      );
    } else if (preserveViewport) {
      final preserveNativeScene = _viewportController.hasNativeGeometry ||
          _viewportController.hasRetainedNativeScene;
      await _viewportController.updateRenderScene(
        _sceneForViewport(scene),
        resetView: false,
        preserveNativeGeometry: preserveNativeScene,
        syncCompatibilitySceneWithNativeGeometry: preserveNativeScene &&
            _projectionMode == RenderSceneProjectionMode.topDown,
        visibleKinds: _visibleKinds,
      );
    } else {
      await _viewportController.loadRenderScene(
        _sceneForViewport(scene),
        visibleKinds: _visibleKinds,
        payloadProjectionMode: _projectionMode,
      );
      await _viewportController.setProjectionMode(_projectionMode);
      await _viewportController.fitCamera();
    }
    if (kDebugMode &&
        _viewportController.backend == RenderSceneViewportBackend.native) {
      final diagnostics = await _viewportController.nativeDiagnostics();
      if (diagnostics != null && mounted && _showDiagnostics) {
        final input = diagnostics['inputObjects'] ?? 0;
        final renderables = diagnostics['renderables'] ?? 0;
        final faceBatches = diagnostics['faceBatches'] ?? renderables;
        final instanceGroups = diagnostics['instanceGroups'] ?? 0;
        final instancedObjects = diagnostics['instancedObjects'] ?? 0;
        final edgeBatches = diagnostics['edgeBatches'] ?? 0;
        final drawCalls = diagnostics['estimatedDrawCalls'] ?? renderables;
        final frames = diagnostics['renderedFrames'] ?? 0;
        final materialReady = diagnostics['materialReady'] == true;
        _updateViewportState(() {
          _statusMessage =
              'Filament: input=$input · renderables=$renderables · '
              'face batches=$faceBatches · instances=$instancedObjects/$instanceGroups · '
              'edge batches=$edgeBatches · '
              'draws=$drawCalls · frames=$frames · '
              'material=${materialReady ? 'ready' : 'FAILED'}';
        });
      }
    }
    await _refreshHistoryState();
    await _refreshProjectUnitSettings();
  }

  Future<void> _refreshProjectUnitSettings() async {
    final isImperial =
        _settings.lengthUnit == 'foot' || _settings.lengthUnit == 'inch';
    final userPreferredSettings = ProjectUnitSettings(
      system: isImperial ? 'imperial' : 'metric',
      length: _settings.lengthUnit,
      angle: _settings.angleUnit,
    );

    final repository = _engineRepository;
    if (!_engineBackedMode || repository == null) {
      if (mounted && _projectUnitSettings != userPreferredSettings) {
        _updateViewportState(() {
          _projectUnitSettings = userPreferredSettings;
        });
      }
      return;
    }
    try {
      final raw = await _projectPersistence.getUnitSettings();
      var settings = ProjectUnitSettings.fromMap(raw);
      final rawLength = raw['length']?.toString();
      final hasCustomLength = rawLength != null && rawLength.isNotEmpty && rawLength != 'meter';
      if ((raw.isEmpty || !hasCustomLength) && _settings.lengthUnit != 'meter') {
        settings = userPreferredSettings;
        await _projectPersistence.setUnitSettings(
          system: settings.system,
          length: settings.length,
          angle: settings.angle,
        );
      }
      if (!mounted) return;
      if (_projectUnitSettings != settings) {
        _updateViewportState(() {
          _projectUnitSettings = settings;
        });
      }
    } catch (_) {
      // Unit display is a presentation preference. Keep the last known value
      // if an optional read fails; authoring remains in metres internally.
    }
  }
}
