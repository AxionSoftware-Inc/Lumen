// ignore_for_file: unused_element, unused_element_parameter

part of 'viewer_app.dart';

enum _WorkspaceExitChoice { save, discard }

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

  Future<void> _saveCurrentProject() async {
    await _saveProjectForExit();
  }

  Future<void> _exportIfc() async {
    if (_isBusy || !_engineBackedMode || _engineRepository == null) return;
    try {
      const typeGroup = XTypeGroup(
        label: 'IFC model',
        extensions: <String>['ifc'],
      );
      final location = await getSaveLocation(
        acceptedTypeGroups: <XTypeGroup>[typeGroup],
        suggestedName: 'project.ifc',
      );
      if (location == null || !mounted) return;
      _updateViewportState(() {
        _isBusy = true;
        _loadError = null;
        _statusMessage = 'Exporting IFC...';
      });
      await _projectPersistence.exportIfc(path: location.path);
      if (!mounted) return;
      _updateViewportState(() {
        _isBusy = false;
        _statusMessage = 'IFC exported: ${location.path}';
      });
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _isBusy = false;
        _loadError = error.toString();
        _statusMessage = 'IFC export failed.';
      });
    }
  }

  Future<void> _openMaterialManager() async {
    final selectedId = _viewportController.selectedElementId ??
        _viewportController.selectedElementIds.firstOrNull;
    final parsedId = selectedId != null ? int.tryParse(selectedId) : null;
    final selectedObj = parsedId != null ? _scene?.objectById(parsedId) : null;
    final pickedMaterial = await BimMaterialManagerDialog.show(
      context,
      selectedObjectId: selectedObj?.elementId,
      selectedObjectKind: selectedObj?.kind,
      selectedObjectName: selectedObj != null
          ? '${BimElementRegistry.standard.displayName(selectedObj.kindKey)} #${selectedObj.elementId}'
          : null,
      onApplyToElement: selectedObj?.elementId == null
          ? null
          : (material) async {
              final service = BimMaterialService(
                commands: _authoringCommands,
                registry: BimMaterialRegistry.instance,
                styleRegistry: _objectStyleRegistry,
              );
              final result = await service.applyMaterialToElement(
                elementId: selectedObj!.elementId!,
                material: material,
                currentScene: _scene,
              );
              await _applyEngineSceneResult(
                result,
                message: 'Material "${material.name}" obyektga qo‘llandi',
              );
            },
    );
    if (pickedMaterial != null && selectedObj == null && mounted) {
      _updateViewportState(() {
        _statusMessage =
            'Material "${pickedMaterial.name}" tanlandi. Obyektga qo‘llash uchun avval obyektni tanlang.';
      });
    }
  }

  Future<void> _showProjectUnitsDialog() async {
    if (_isBusy || !_engineBackedMode || _engineRepository == null) return;
    try {
      final current = await _projectPersistence.getUnitSettings();
      if (!mounted) return;
      var system = (current['system'] as String?) ?? 'metric';
      var length = (current['length'] as String?) ?? 'meter';
      final saved = await showDialog<bool>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Project units'),
            content: SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  DropdownButtonFormField<String>(
                    initialValue: system,
                    decoration: const InputDecoration(labelText: 'System'),
                    items: const <DropdownMenuItem<String>>[
                      DropdownMenuItem(value: 'metric', child: Text('Metric')),
                      DropdownMenuItem(
                          value: 'imperial', child: Text('Imperial')),
                    ],
                    onChanged: (value) {
                      if (value != null) setDialogState(() => system = value);
                    },
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    initialValue: length,
                    decoration: const InputDecoration(labelText: 'Length'),
                    items: const <DropdownMenuItem<String>>[
                      DropdownMenuItem(
                          value: 'millimeter', child: Text('Millimeter')),
                      DropdownMenuItem(
                          value: 'centimeter', child: Text('Centimeter')),
                      DropdownMenuItem(value: 'meter', child: Text('Meter')),
                      DropdownMenuItem(value: 'inch', child: Text('Inch')),
                      DropdownMenuItem(value: 'foot', child: Text('Foot')),
                    ],
                    onChanged: (value) {
                      if (value != null) setDialogState(() => length = value);
                    },
                  ),
                ],
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Apply'),
              ),
            ],
          ),
        ),
      );
      if (saved != true || !mounted) return;
      await _projectPersistence.setUnitSettings(
        system: system,
        length: length,
        angle: 'degrees',
      );
      final result = await _sceneViews.refresh();
      await _applyLoadResult(
        result,
        sourceLabel: 'Project units',
        preserveViewport: true,
      );
      _updateViewportState(() {
        _projectHasChanges = true;
        _statusMessage = 'Project units: ${_projectUnitSettings.lengthSymbol}';
      });
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _loadError = error.toString();
        _statusMessage = 'Project units could not be updated.';
      });
    }
  }

  Future<bool> _saveProjectForExit() async {
    final repository = _engineRepository;
    if (!_engineBackedMode || repository == null || _isBusy) {
      _updateViewportState(() {
        _statusMessage = 'Saving requires a native engine session.';
      });
      return false;
    }
    _updateViewportState(() {
      _isBusy = true;
      _loadError = null;
      _statusMessage = 'Saving project...';
    });
    try {
      final file = await _projectPersistence.saveToDefaultLocation();
      try {
        await _recoveryStore.deleteForProject(_currentProjectName);
      } catch (_) {
        // Explicit save is already durable; recovery cleanup is best-effort.
      }
      if (!mounted) return false;
      _updateViewportState(() {
        _isBusy = false;
        _projectHasChanges = false;
        _statusMessage = 'Saved: ${file.path}';
      });
      return true;
    } catch (error) {
      if (!mounted) return false;
      _updateViewportState(() {
        _isBusy = false;
        _loadError = error.toString();
        _statusMessage = 'Project save failed.';
      });
      return false;
    }
  }

  Future<void> _requestReturnToStart() async {
    final returnToStart = widget.onReturnToStart;
    if (returnToStart == null || !mounted || _isBusy) {
      return;
    }
    if (_scene == null) {
      await returnToStart();
      return;
    }

    if (!_projectHasChanges) {
      await _saveStartScreenProjectPreview();
      try {
        await _recoveryStore.deleteForProject(_currentProjectName);
      } catch (_) {}
      await returnToStart();
      return;
    }

    final choice = await showDialog<_WorkspaceExitChoice>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Close project?'),
        content: const Text(
          'Save the open project before leaving ${ArvelaBrand.name}?',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(
              _WorkspaceExitChoice.discard,
            ),
            child: const Text("Don't save"),
          ),
          FilledButton(
            onPressed: _engineBackedMode
                ? () => Navigator.of(context).pop(
                      _WorkspaceExitChoice.save,
                    )
                : null,
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (!mounted || choice == null) return;
    if (choice == _WorkspaceExitChoice.save) {
      final saved = await _saveProjectForExit();
      if (!saved || !mounted) return;
    }
    if (choice == _WorkspaceExitChoice.discard) {
      try {
        await _recoveryStore.deleteForProject(_currentProjectName);
      } catch (_) {}
    }
    await _saveStartScreenProjectPreview();
    await returnToStart();
  }

  /// Captures the last visible workspace view for the matching template card.
  ///
  /// The live Android renderer remains untouched. The boundary is captured at
  /// a small target size and persisted as an optional image cache, so the next
  /// start-screen build only decodes one small bitmap per card instead of
  /// reopening a project or rendering a full model.
  Future<void> _saveStartScreenProjectPreview() async {
    final repository = widget.projectPreviewRepository;
    final projectKey = widget.projectPreviewKey?.trim();
    final scene = _scene;
    if (repository == null ||
        projectKey == null ||
        projectKey.isEmpty ||
        scene == null) {
      return;
    }

    _updateViewportState(() => _isCapturingProjectPreview = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      List<int>? imageBytes;
      final renderObject =
          _projectPreviewBoundaryKey.currentContext?.findRenderObject();
      if (renderObject is RenderRepaintBoundary && renderObject.hasSize) {
        final viewportWidth = renderObject.size.width;
        if (viewportWidth > 1.0) {
          final pixelRatio =
              (640.0 / viewportWidth).clamp(0.25, 1.0).toDouble();
          try {
            final image = await renderObject.toImage(pixelRatio: pixelRatio);
            try {
              if (await _previewImageHasContent(image)) {
                final byteData = await image.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                imageBytes = byteData?.buffer.asUint8List();
              }
            } finally {
              image.dispose();
            }
          } catch (_) {
            // PlatformView capture is not available on every Android
            // composition mode. The semantic renderer below is the safe
            // fallback and still uses the last tab's camera/view state.
          }
        }
      }

      imageBytes ??= await _renderSemanticStartScreenPreview(scene);
      final bytes = imageBytes;
      if (bytes == null || bytes.isEmpty) return;

      final tab = _viewWorkspace.activeTab;
      final tabLabel = tab?.label.trim();
      final label = tabLabel == null || tabLabel.isEmpty
          ? _projectionMode.modeLabel
          : tabLabel;
      await repository.save(
        projectKey,
        StartScreenProjectPreview(
          imageBytes: bytes,
          viewLabel: label,
          capturedAt: DateTime.now().toUtc(),
          viewId: tab?.id,
          viewKind: tab?.kind.name,
          viewLevelId: tab?.levelId,
          viewProjectionMode: tab?.projectionMode?.name,
        ),
      );
    } catch (_) {
      // Preview capture is an optional UX cache. Closing a project must never
      // fail because PlatformView or bitmap capture is unavailable.
    } finally {
      _updateViewportState(() => _isCapturingProjectPreview = false);
    }
  }

  Future<bool> _previewImageHasContent(ui.Image image) async {
    final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (rgba == null || image.width <= 0 || image.height <= 0) return false;
    final pixelCount = image.width * image.height;
    final stride = math.max(1, pixelCount ~/ 1024);
    final firstRed = rgba.getUint8(0);
    final firstGreen = rgba.getUint8(1);
    final firstBlue = rgba.getUint8(2);
    var samples = 0;
    var opaque = 0;
    var varied = 0;
    for (var pixel = 0; pixel < pixelCount; pixel += stride) {
      final offset = pixel * 4;
      if (offset + 3 >= rgba.lengthInBytes) break;
      final red = rgba.getUint8(offset);
      final green = rgba.getUint8(offset + 1);
      final blue = rgba.getUint8(offset + 2);
      final alpha = rgba.getUint8(offset + 3);
      samples += 1;
      if (alpha > 20) opaque += 1;
      if ((red - firstRed).abs() +
              (green - firstGreen).abs() +
              (blue - firstBlue).abs() >
          12) {
        varied += 1;
      }
    }
    return samples > 0 &&
        opaque / samples >= 0.8 &&
        varied >= math.max(3, samples ~/ 200);
  }

  Future<List<int>?> _renderSemanticStartScreenPreview(
    RenderScene scene,
  ) async {
    final viewportScene = _sceneForViewport(scene);
    if (viewportScene.objects.isEmpty) return null;
    const width = 640;
    const height = 360;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final painter = FallbackRenderScenePainter(
      scene: viewportScene,
      visibleKinds: _visibleKinds,
      selectedElementIds: const <String>{},
      activeElementId: null,
      selectedLevelId: null,
      highlightedElementId: null,
      projectionMode: _projectionMode,
      interactionMode: RenderSceneInteractionMode.select,
      orbitProjectionStyle: _orbitProjectionStyle,
      displayStyle: _displayStyle,
      viewportTheme: widget.viewportTheme,
      camera: _viewportController.camera,
      planCamera: _viewportController.planCamera,
      draftWallStart: null,
      draftWallEnd: null,
      draftOpening: null,
      draftSurface: null,
      draftWallThicknessMeters:
          _ViewerHomePageState._defaultWallThicknessMeters,
      draftWallHeightMeters: _ViewerHomePageState._defaultWallHeightMeters,
      showObjectLabels: false,
      showReferenceGrid: false,
      units: _projectUnitSettings,
    );
    painter.paint(canvas, const Size(640.0, 360.0));
    final image = await recorder.endRecording().toImage(width, height);
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      return byteData?.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  void _scheduleRecoveryAutosave() {
    _recoveryAutosaveTimer?.cancel();
    if (!_projectHasChanges || !_engineBackedMode) return;
    _recoveryAutosaveTimer = Timer(const Duration(seconds: 2), () {
      unawaited(_writeRecoveryAutosave());
    });
  }

  Future<void> _writeRecoveryAutosave({bool ignoreBusy = false}) async {
    if (!_projectHasChanges || !_engineBackedMode || _recoveryWriteInFlight) {
      return;
    }
    if (_isBusy && !ignoreBusy) {
      _scheduleRecoveryAutosave();
      return;
    }
    final repository = _engineRepository;
    if (repository == null) return;
    _recoveryWriteInFlight = true;
    try {
      final json = await repository.snapshotProjectJson();
      await _recoveryStore.write(
        projectName: _currentProjectName,
        json: json,
      );
    } catch (_) {
      // Recovery must never interrupt authoring or explicit saving.
    } finally {
      _recoveryWriteInFlight = false;
    }
  }

  Future<void> _refreshHistoryState() async {
    final repository = _engineRepository;
    if (!_engineBackedMode || repository == null) {
      _updateViewportState(() {
        _canUndo = false;
        _canRedo = false;
      });
      return;
    }
    try {
      final counts = await repository.historyCounts();
      if (!mounted) return;
      _updateViewportState(() {
        _canUndo = counts.undoCount > 0;
        _canRedo = counts.redoCount > 0;
      });
    } catch (_) {
      if (mounted) {
        _updateViewportState(() {
          _canUndo = false;
          _canRedo = false;
        });
      }
    }
  }

  Future<void> _undoProject() async {
    final repository = _engineRepository;
    if (!_engineBackedMode || repository == null || _isBusy || !_canUndo) {
      return;
    }
    _updateViewportState(() {
      _isBusy = true;
      _statusMessage = 'Undoing...';
      _loadError = null;
    });
    try {
      final result = await repository.undo();
      await _applyLoadResult(result, sourceLabel: 'Undo');
      _updateViewportState(() {
        _projectHasChanges = true;
        _statusMessage = 'Undo applied.';
      });
      _scheduleRecoveryAutosave();
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _isBusy = false;
        _loadError = error.toString();
        _statusMessage = 'Undo failed.';
      });
      await _refreshHistoryState();
    }
  }

  Future<void> _redoProject() async {
    final repository = _engineRepository;
    if (!_engineBackedMode || repository == null || _isBusy || !_canRedo) {
      return;
    }
    _updateViewportState(() {
      _isBusy = true;
      _statusMessage = 'Redoing...';
      _loadError = null;
    });
    try {
      final result = await repository.redo();
      await _applyLoadResult(result, sourceLabel: 'Redo');
      _updateViewportState(() {
        _projectHasChanges = true;
        _statusMessage = 'Redo applied.';
      });
      _scheduleRecoveryAutosave();
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _isBusy = false;
        _loadError = error.toString();
        _statusMessage = 'Redo failed.';
      });
      await _refreshHistoryState();
    }
  }

  Future<void> _openDocumentationWorkspace() async {
    final scene = _scene;
    if (scene == null || !mounted) return;
    final composedSheet = _sheetWorkspace.activeSheet;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (context) => DocumentationWorkspacePage(
          scene: _sheetSourceScene ?? scene,
          activeLevelId: _activeLevelId,
          initialProjectName: ArvelaBrand.projectName,
          composedSheet: composedSheet,
          composedScenes: Map<String, RenderScene>.unmodifiable(
            _sheetViewScenes,
          ),
        ),
      ),
    );
  }

  OpenedViewTab? _openedViewTabById(String id) => _viewWorkspace.tabById(id);

  void _updateViewPresentation(
    String viewId, {
    RenderSceneDisplayStyle? displayStyle,
    RenderSceneOrbitProjectionStyle? orbitProjectionStyle,
  }) {
    if (!mounted) return;
    final current = _viewWorkspace.tabById(viewId);
    if (current == null) return;
    final updated = current.copyWith(
      displayStyle: displayStyle,
      orbitProjectionStyle: orbitProjectionStyle,
    );
    _viewWorkspace.savePresentation(
      viewId,
      displayStyle: updated.displayStyle,
      orbitProjectionStyle: updated.orbitProjectionStyle,
    );
    _sheetWorkspace.updateViewPresentation(
      viewId,
      displayStyle: updated.displayStyle,
      orbitProjectionStyle: updated.orbitProjectionStyle,
    );
    if (updated.displayStyle == current.displayStyle &&
        updated.orbitProjectionStyle == current.orbitProjectionStyle) {
      return;
    }
    _updateViewportState(() {});
  }

  void _updateActiveViewPresentation({
    RenderSceneDisplayStyle? displayStyle,
    RenderSceneOrbitProjectionStyle? orbitProjectionStyle,
  }) {
    final activeId = _activeViewTabId;
    if (activeId == null) return;
    _updateViewPresentation(
      activeId,
      displayStyle: displayStyle,
      orbitProjectionStyle: orbitProjectionStyle,
    );
  }

  void _saveActiveViewPresentation() {
    _updateActiveViewPresentation(
      displayStyle: _displayStyle,
      orbitProjectionStyle: _orbitProjectionStyle,
    );
    final activeId = _activeViewTabId;
    if (activeId != null) {
      final currentTab = _openedViewTabById(activeId);
      if (currentTab != null &&
          currentTab.kind == OpenedViewKind.threeD &&
          _projectionMode == RenderSceneProjectionMode.isometric) {
        final updatedTab = currentTab.copyWith(
          cameraState: _viewportController.camera,
          displayStyle: _displayStyle,
          orbitProjectionStyle: _orbitProjectionStyle,
        );
        _viewWorkspace.replaceTab(updatedTab);
      }
    }
  }

  void _onCameraChangedForActiveTab() {
    final activeId = _activeViewTabId;
    if (activeId == null) return;
    final currentTab = _openedViewTabById(activeId);
    if (currentTab != null && currentTab.isCameraView) {
      final updatedTab = currentTab.copyWith(
        cameraState: _viewportController.camera,
      );
      _viewWorkspace.replaceTab(updatedTab);
    }
  }

  Future<void> _restoreViewPresentation(OpenedViewTab tab) async {
    _updateViewportState(() {
      _displayStyle = tab.displayStyle;
      _usesProjectionDefaultDisplayStyle = false;
      _orbitProjectionStyle = tab.orbitProjectionStyle;
    });
    await _viewportController.setOrbitProjectionStyle(
      tab.orbitProjectionStyle,
    );
    await _viewportController.setDisplayStyle(tab.displayStyle);
    if (tab.cameraState != null) {
      await _viewportController.setOrbitOrientation(
        yawRadians: tab.cameraState!.yawRadians,
        pitchRadians: tab.cameraState!.pitchRadians,
      );
    }
  }

  Future<void> _createCamera3dViewTab() async {
    final cameraCount = _viewWorkspace.cameraViews.length + 1;
    var currentCamera = await _viewportController.getLiveCamera();
    if (_viewportController.projectionMode.isPlanar) {
      final planCenter = _viewportController.planCamera.center;
      currentCamera = RenderSceneCameraState(
        center: RenderScenePoint(
          x: planCenter.x,
          y: planCenter.y,
          z: _scene?.bounds.center.z ?? planCenter.z,
        ),
        distance: currentCamera.distance,
        yawRadians: currentCamera.yawRadians,
        pitchRadians: currentCamera.pitchRadians,
        zoomScale: currentCamera.zoomScale,
      );
    }
    final tabId = 'camera-$cameraCount-${DateTime.now().millisecondsSinceEpoch}';
    final tab = OpenedViewTab(
      id: tabId,
      label: 'Kamera $cameraCount',
      kind: OpenedViewKind.threeD,
      projectionMode: RenderSceneProjectionMode.isometric,
      orbitProjectionStyle: _orbitProjectionStyle,
      displayStyle: _displayStyle,
      cameraState: currentCamera,
    );
    _viewWorkspace.registerCameraView(tab);
    await _openViewTab(tab);
    if (!mounted) return;
    _updateViewportState(() {
      _showSidePanel = true;
      _sidePanelTab = WorkspaceSidePanelTab.inspector;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '"Kamera $cameraCount" yaratildi. Viewportda kadrni moslang va Render tugmasini bosing.',
        ),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Future<void> _deleteCameraView(String cameraId) async {
    _viewWorkspace.removeCameraView(cameraId);
    if (_activeViewTabId == cameraId) {
      await _open3dViewTab();
    }
    _viewWorkspace.removeTab(cameraId);
    if (!mounted) return;
    _updateViewportState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Kamera o‘chirildi'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  OpenedViewTab _tabWithSavedPresentation(OpenedViewTab tab) {
    return _viewWorkspace.withSavedPresentation(tab);
  }

  Future<void> _openViewTab(OpenedViewTab tab) {
    if (_workspaceBusy || !mounted) return Future<void>.value();
    return _runViewNavigation(() => _openViewTabNow(tab));
  }

  Future<void> _openViewTabNow(OpenedViewTab tab) async {
    _saveActiveViewPresentation();
    final requested = _tabWithSavedPresentation(tab);
    final transition = ViewTabLifecycleController(_viewWorkspace).open(
      requested,
      activate: _activateViewTab,
    );
    if (mounted) _updateViewportState(() {});
    try {
      await transition;
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _loadError = error.toString();
        _statusMessage = '${requested.label} could not be opened.';
      });
    }
  }

  Future<void> _activateViewTab(OpenedViewTab tab) async {
    if (tab.kind != OpenedViewKind.sheet &&
        _sheetWorkspace.activeSheet != null) {
      _sheetWorkspace.closeSheet();
    }
    switch (tab.kind) {
      case OpenedViewKind.threeD:
        await _setProjectionModeNow(
          tab.projectionMode ?? RenderSceneProjectionMode.isometric,
        );
        if (tab.cameraState case final savedCamera?) {
          await _viewportController.restoreCameraState(savedCamera);
        }
      case OpenedViewKind.floorPlan:
        final targetMode =
            tab.projectionMode ?? RenderSceneProjectionMode.topDown;
        if (tab.levelId != null) {
          await _setActiveLevelNow(
            tab.levelId,
            targetProjectionMode: targetMode,
          );
        }
        await _setProjectionModeNow(targetMode);
      case OpenedViewKind.elevation:
        await _setProjectionModeNow(
          tab.projectionMode ?? RenderSceneProjectionMode.northElevation,
        );
      case OpenedViewKind.section:
        final section = tab.section;
        if (section != null) await _openProjectSection(section);
      case OpenedViewKind.sheet:
        if (tab.sheetId != null) _openSheet(tab.sheetId!);
      case OpenedViewKind.schedule:
        // Schedules are rendered in the main workspace from the current
        // authoritative scene; no camera or native navigation is required.
        break;
    }
    if (tab.kind != OpenedViewKind.sheet) {
      await _restoreViewPresentation(tab);
    }
  }

  Future<void> _openScheduleViewTab(ProjectScheduleKind kind) {
    final label = switch (kind) {
      ProjectScheduleKind.rooms => 'Room schedule',
      ProjectScheduleKind.quantities => 'Quantity takeoff',
      ProjectScheduleKind.doors => 'Door schedule',
      ProjectScheduleKind.windows => 'Window schedule',
      ProjectScheduleKind.walls => 'Wall schedule',
    };
    return _openViewTab(OpenedViewTab(
      id: 'schedule-${kind.name}',
      label: label,
      kind: OpenedViewKind.schedule,
      scheduleKind: kind,
    ));
  }

  Future<void> _open3dViewTab() {
    return _openViewTab(OpenedViewTab(
      id: ViewWorkspaceStore.threeDViewId,
      label: '3D View',
      kind: OpenedViewKind.threeD,
      projectionMode: RenderSceneProjectionMode.isometric,
    ));
  }

  Future<void> _openFloorPlanViewTab(int levelId) async {
    final level = _scene?.levelById(levelId);
    if (level == null) return;
    await _openViewTab(OpenedViewTab(
      id: ViewWorkspaceStore.floorPlanId(levelId),
      label: '${level.name} plan',
      kind: OpenedViewKind.floorPlan,
      projectionMode: RenderSceneProjectionMode.topDown,
      levelId: levelId,
    ));
  }

  Future<void> _openElevationViewTab(
    RenderSceneProjectionMode mode,
  ) {
    return _openViewTab(OpenedViewTab(
      id: 'elevation-${mode.name}',
      label: mode.shortLabel,
      kind: OpenedViewKind.elevation,
      projectionMode: mode,
    ));
  }

  Future<void> _openSectionViewTab(RenderSceneSection section) {
    return _openViewTab(OpenedViewTab(
      id: 'section-${section.name}',
      label: section.name,
      kind: OpenedViewKind.section,
      projectionMode: projectionModeForSection(section),
      section: section,
    ));
  }

  Future<void> _openSheetViewTab(String sheetId) {
    final sheet = _sheetWorkspace.sheets.firstWhere(
      (item) => item.id == sheetId,
      orElse: () => const ProjectSheet(id: '', number: '', title: ''),
    );
    if (sheet.id.isEmpty) return Future<void>.value();
    return _openViewTab(OpenedViewTab(
      id: 'sheet-${sheet.id}',
      label: '${sheet.number} - ${sheet.title}',
      kind: OpenedViewKind.sheet,
      sheetId: sheet.id,
    ));
  }

  Future<void> _selectOpenedViewTab(String tabId) {
    if (_workspaceBusy || !mounted) return Future<void>.value();
    return _runViewNavigation(() => _selectOpenedViewTabNow(tabId));
  }

  Future<void> _selectOpenedViewTabNow(String tabId) async {
    final target = _viewWorkspace.tabById(tabId);
    if (target == null || _activeViewTabId == tabId) return;
    _saveActiveViewPresentation();
    final transition = ViewTabLifecycleController(_viewWorkspace).select(
      tabId,
      activate: _activateViewTab,
    );
    if (mounted) _updateViewportState(() {});
    try {
      await transition;
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _loadError = error.toString();
        _statusMessage = '${target.label} could not be opened.';
      });
    }
  }

  Future<void> _closeOpenedViewTab(String tabId) async {
    if (!mounted || _workspaceBusy || _tabCloseInFlight) return;
    _tabCloseInFlight = true;
    try {
      await _runStrictViewNavigation(() => _closeOpenedViewTabNow(tabId));
    } finally {
      _tabCloseInFlight = false;
    }
  }

  Future<void> _closeOpenedViewTabNow(String tabId) async {
    if (_openedViewTabs.length <= 1) {
      if (_openedViewTabs.any((tab) => tab.id == tabId)) {
        await _requestReturnToStart();
      }
      return;
    }
    _saveActiveViewPresentation();
    ViewTabCloseResult? result;
    try {
      result = await ViewTabLifecycleController(_viewWorkspace).close(
        tabId,
        activate: _activateViewTab,
      );
    } catch (error) {
      if (mounted) {
        _updateViewportState(() {
          _loadError = error.toString();
          _statusMessage = 'View tab could not be closed.';
        });
      }
      return;
    }
    if (result == null || !result.found) return;
    final closing = result.closing;
    if (closing?.kind == OpenedViewKind.sheet &&
        _sheetWorkspace.activeSheetId == closing?.sheetId) {
      _sheetWorkspace.closeSheet();
    }
    if (mounted) _updateViewportState(() {});
  }

  void _createSheet() {
    final sheet = _sheetWorkspace.createSheet();
    final tab = OpenedViewTab(
      id: 'sheet-${sheet.id}',
      label: '${sheet.number} - ${sheet.title}',
      kind: OpenedViewKind.sheet,
      sheetId: sheet.id,
    );
    _updateViewportState(() {
      _viewWorkspace.addTab(tab);
      _activeViewTabId = tab.id;
      _showSidePanel = true;
      _sidePanelTab = WorkspaceSidePanelTab.projectBrowser;
      _statusMessage = '${sheet.number} sheet opened.';
    });
  }

  void _openSheet(String sheetId) {
    _sheetWorkspace.openSheet(sheetId);
    final sheet = _sheetWorkspace.activeSheet;
    _updateViewportState(() {
      _showSidePanel = true;
      _sidePanelTab = WorkspaceSidePanelTab.projectBrowser;
      _statusMessage =
          sheet == null ? _statusMessage : '${sheet.number} · ${sheet.title}';
    });
  }

  void _closeActiveSheet() {
    final sheetId = _sheetWorkspace.activeSheetId;
    if (sheetId != null) unawaited(_closeOpenedViewTab('sheet-$sheetId'));
  }

  Future<bool> _placeSheetView(
    SheetViewReference view,
    double normalizedX,
    double normalizedY,
  ) async {
    final currentScene = _scene;
    if (currentScene == null || _sheetWorkspace.activeSheet == null) {
      return false;
    }
    if (_sheetWorkspace.activeSheet!.placements
        .any((placement) => placement.view.id == view.id)) {
      return false;
    }

    _updateViewportState(() {
      _statusMessage = 'Preparing ${view.label} for the sheet...';
    });
    try {
      RenderScene resolvedScene;
      if (view.kind == SheetViewKind.section &&
          view.section != null &&
          _engineBackedMode) {
        final result = await _sceneViews.section(
          view.section!.start,
          view.section!.end,
        );
        resolvedScene = result.scene ?? currentScene;
      } else {
        var source = _sheetSourceScene;
        if (source == null) {
          if (_engineBackedMode) {
            final result = await _sceneViews.setFullSceneRenderScope(true);
            source = result.scene ?? currentScene;
          } else {
            source = currentScene;
          }
          _viewWorkspace.cacheSheetSource(source);
        }
        resolvedScene = view.kind == SheetViewKind.floorPlan
            ? source.filteredByLevel(view.levelId)
            : source;
      }

      _viewWorkspace.cacheSheetScene(view.id, resolvedScene);
      final placed = _sheetWorkspace.placeView(
        view: view,
        centerX: normalizedX,
        centerY: normalizedY,
      );
      if (mounted) {
        _updateViewportState(() {
          _statusMessage = placed
              ? '${view.label} placed on the sheet.'
              : '${view.label} bu sheetda allaqachon bor.';
        });
      }
      return placed;
    } catch (error) {
      if (mounted) {
        _updateViewportState(() {
          _statusMessage = '${view.label} could not be placed on the sheet.';
          _loadError = error.toString();
        });
      }
      return false;
    }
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
