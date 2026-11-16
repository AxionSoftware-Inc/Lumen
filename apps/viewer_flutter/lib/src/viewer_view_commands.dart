// ignore_for_file: unused_element, unused_element_parameter

part of 'viewer_app.dart';

extension _ViewerViewCommands on _ViewerHomePageState {
  void _ensureNavigationScene(
    RenderSceneLoadResult result, {
    required String label,
  }) {
    if (result.scene != null) return;
    final detail = result.errors.isEmpty
        ? 'The engine returned an empty RenderScene.'
        : result.errors.join('\n');
    throw StateError('$label failed: $detail');
  }

  Future<void> _fitCamera() async {
    final requestedMode = _projectionMode;
    _updateViewportState(() {
      _statusMessage = requestedMode.fitLabel;
    });

    await _viewportController.fitCamera();
    if (!mounted || _projectionMode != requestedMode) return;
    _updateViewportState(() {
      _statusMessage = requestedMode.statusLabel;
    });
  }

  Future<void> _loadFamilyIntoProject() async {
    final session = _engineRepository;
    final scene = _scene;
    if (!_engineBackedMode ||
        session == null ||
        scene == null ||
        _workspaceBusy) {
      return;
    }

    try {
      await FamilyFileStore.ensureBuiltInFamilies();
      final storedFamilies = await FamilyFileStore.listStored();
      final asset = await _chooseFamilyAsset(storedFamilies);
      if (!mounted || asset == null) return;
      final selected = _selectedObject(scene);
      final hostWall = selected?.kindKey == 'wall' ? selected : null;
      final placement = await _chooseFamilyPlacement(
        asset.document,
        scene,
        hostWall: hostWall,
      );
      if (!mounted || placement == null) return;
      if (session is! FamilyAuthoringGateway) {
        throw StateError(
            'Current project session does not expose Family edits.');
      }
      final familyGateway = session as FamilyAuthoringGateway;
      _updateViewportState(() {
        _isBusy = true;
        _loadError = null;
        _statusMessage = 'Placing ${asset.document.name}...';
      });
      final result = await FamilyInstanceAdapter.place(
        family: asset.document,
        type: placement.type,
        familyAssetPath: asset.path,
        levelId: placement.levelId,
        position: RenderScenePoint(x: placement.x, y: placement.y, z: 0.0),
        offsetMeters: placement.offsetMeters,
        creationGateway: session,
        authoringGateway: familyGateway,
        availableDocuments: storedFamilies.map((family) => family.document),
        hostWallId: hostWall?.elementId,
        hostWall: hostWall,
      );
      await _applyEngineSceneResult(
        result.scene,
        message: '${asset.document.name} · ${result.type.name} placed.',
        revealElementId: result.elementId,
        selectElementId: result.elementId,
      );
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _loadError = error.toString();
        _statusMessage = 'Family placement failed.';
      });
    } finally {
      if (mounted) _updateViewportState(() => _isBusy = false);
    }
  }

  Future<
      ({
        FamilyTypeDefinition type,
        int levelId,
        double x,
        double y,
        double offsetMeters,
      })?> _chooseFamilyPlacement(
    FamilyDocument family,
    RenderScene scene, {
    RenderSceneObject? hostWall,
  }) async {
    final levels = scene.levels;
    if (levels.isEmpty || family.types.isEmpty) return null;
    final isHostedOpening = family.category == FamilyCategory.door ||
        family.category == FamilyCategory.window;
    final isHostedFamily =
        isHostedOpening || family.category == FamilyCategory.wallSweep;
    var selectedType = family.types.first;
    var selectedLevelId = hostWall?.levelId ??
        scene.levelById(_activeLevelId)?.levelId ??
        levels.first.levelId;
    final bounds =
        scene.bounds.isFinite ? scene.bounds : RenderSceneBounds.zero();
    final hostWallCenter =
        hostWall == null ? null : RenderSceneQueries.wallCenterPoint(hostWall);
    final hostWallLength =
        hostWall == null ? null : RenderSceneQueries.wallLength(hostWall);
    final initialPoint = hostWall == null || hostWallLength == null
        ? bounds.center
        : RenderSceneQueries.wallPointAtOffset(
              hostWall,
              hostWallLength * 0.5,
            ) ??
            hostWallCenter ??
            bounds.center;
    final initialOffset = hostWallLength != null && hostWallLength.isFinite
        ? hostWallLength * 0.5
        : 0.0;
    final hostedPlacementAvailable = !isHostedFamily ||
        (hostWall != null &&
            hostWallLength != null &&
            hostWallLength.isFinite &&
            hostWallLength > 0.0);
    final xController = TextEditingController(
      text: initialPoint.x.toStringAsFixed(2),
    );
    final yController = TextEditingController(
      text: initialPoint.y.toStringAsFixed(2),
    );
    final offsetController = TextEditingController(
      text: initialOffset.toStringAsFixed(2),
    );
    final result = await showDialog<
        ({
          FamilyTypeDefinition type,
          int levelId,
          double x,
          double y,
          double offsetMeters,
        })>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocalState) => AlertDialog(
          title: Text('Place ${family.name}'),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${family.category.name} family',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<FamilyTypeDefinition>(
                    initialValue: selectedType,
                    decoration: const InputDecoration(
                      labelText: 'Family type',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: family.types
                        .map((item) => DropdownMenuItem<FamilyTypeDefinition>(
                              value: item,
                              child: Text(item.name),
                            ))
                        .toList(growable: false),
                    onChanged: (value) {
                      if (value != null) {
                        setLocalState(() => selectedType = value);
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    initialValue: selectedLevelId,
                    decoration: const InputDecoration(
                      labelText: 'Level',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: levels
                        .map((level) => DropdownMenuItem<int>(
                              value: level.levelId,
                              child: Text(level.name),
                            ))
                        .toList(growable: false),
                    onChanged: (value) {
                      if (value != null) {
                        setLocalState(() => selectedLevelId = value);
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  if (isHostedFamily)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          hostWall == null
                              ? 'Select a host wall in the viewport before placing this family.'
                              : 'Host wall #${hostWall.elementId ?? '-'} · direction-aware placement',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    )
                  else
                    const SizedBox.shrink(),
                  if (family.category == FamilyCategory.wallSweep &&
                      hostWall != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: _NumericField(
                        label: 'Along wall (m)',
                        controller: offsetController,
                        onChanged: (_) {},
                      ),
                    ),
                  if (!isHostedFamily)
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: _NumericField(
                            label: 'X (m)',
                            controller: xController,
                            onChanged: (_) {},
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _NumericField(
                            label: 'Y (m)',
                            controller: yController,
                            onChanged: (_) {},
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: hostedPlacementAvailable
                  ? () {
                      final x = double.tryParse(xController.text.trim());
                      final y = double.tryParse(yController.text.trim());
                      final offset = family.category == FamilyCategory.wallSweep
                          ? double.tryParse(offsetController.text.trim())
                          : initialOffset;
                      if (!isHostedFamily &&
                          (x == null ||
                              y == null ||
                              !x.isFinite ||
                              !y.isFinite)) {
                        return;
                      }
                      if (isHostedFamily &&
                          (offset == null ||
                              !offset.isFinite ||
                              offset < 0.0 ||
                              (hostWallLength != null &&
                                  offset > hostWallLength))) {
                        return;
                      }
                      Navigator.of(dialogContext).pop((
                        type: selectedType,
                        levelId: selectedLevelId,
                        x: x ?? initialPoint.x,
                        y: y ?? initialPoint.y,
                        offsetMeters: isHostedFamily ? offset! : 0.0,
                      ));
                    }
                  : null,
              child: const Text('Place'),
            ),
          ],
        ),
      ),
    );
    // The dialog route can still run one final rebuild after `showDialog`
    // completes (especially when the numeric keyboard was just dismissed).
    // Disposing these controllers here races that rebuild and makes Flutter
    // read a disposed controller. They are short-lived route-owned inputs;
    // let the route release them after its final frame instead.
    return result;
  }

  Future<FamilyAssetFile?> _chooseFamilyAsset(
    List<FamilyAssetFile> storedFamilies,
  ) async {
    if (storedFamilies.isEmpty) return FamilyFileStore.open();
    final choice = await FamilyLibraryDialog.show(
      context,
      assets: storedFamilies,
    );
    if (choice == null) return null;
    if (choice.browseFile) return FamilyFileStore.open();
    return choice.asset;
  }

  Future<void> _setProjectionMode(RenderSceneProjectionMode mode) {
    if (!mounted || _workspaceBusy) return Future<void>.value();
    return _runViewNavigation(() => _setProjectionModeNow(mode));
  }

  Future<void> _setViewCubeView(ViewportViewCubeView view) {
    final activeTab =
        _activeViewTabId == null ? null : _openedViewTabById(_activeViewTabId!);
    if (!mounted ||
        _workspaceBusy ||
        activeTab?.kind != OpenedViewKind.threeD) {
      return Future<void>.value();
    }
    // ViewCube navigation changes only the camera. It must not use the
    // workspace busy overlay used by scene/projection loads; the scene is
    // already resident in the native renderer.
    return _viewNavigation.runLatest((isCurrent) async {
      _updateViewportState(() {
        _activeSectionView = null;
        _projectionMode = RenderSceneProjectionMode.isometric;
        _statusMessage = '3D ${view.label} view';
      });
      if (_viewportController.projectionMode !=
          RenderSceneProjectionMode.isometric) {
        await _viewportController.setProjectionMode(
          RenderSceneProjectionMode.isometric,
        );
      }
      final currentCamera = _viewportController.camera;
      final isDirectOrbit = view.label == 'Orbit';
      final frameCount = isDirectOrbit ? 1 : 16;
      final yawDelta = _shortestOrbitAngleDelta(
        currentCamera.yawRadians,
        view.yawRadians,
      );
      for (var frame = 1; frame <= frameCount; frame++) {
        if (!mounted || !isCurrent()) return;
        final progress = isDirectOrbit
            ? 1.0
            : Curves.easeInOutCubic.transform(frame / frameCount);
        _viewportController.previewOrbitOrientation(
          yawRadians: currentCamera.yawRadians + yawDelta * progress,
          pitchRadians: currentCamera.pitchRadians +
              (view.pitchRadians - currentCamera.pitchRadians) * progress,
        );
        if (frame < frameCount) {
          await Future<void>.delayed(const Duration(milliseconds: 16));
        }
      }
      if (!mounted || !isCurrent()) return;
      // One authoritative final write makes face taps deterministic even if
      // the last frame callback was coalesced behind a renderer transaction.
      await _viewportController.setOrbitOrientation(
        yawRadians: view.yawRadians,
        pitchRadians: view.pitchRadians,
      );
    });
  }

  void _previewViewCubeOrbit(ViewportViewCubeView view) {
    final activeTab =
        _activeViewTabId == null ? null : _openedViewTabById(_activeViewTabId!);
    if (!mounted ||
        _workspaceBusy ||
        activeTab?.kind != OpenedViewKind.threeD) {
      return;
    }
    if (_projectionMode != RenderSceneProjectionMode.isometric) {
      _updateViewportState(() {
        _activeSectionView = null;
        _projectionMode = RenderSceneProjectionMode.isometric;
        _statusMessage = '3D orbit';
      });
      unawaited(
        _viewportController.setProjectionMode(
          RenderSceneProjectionMode.isometric,
        ),
      );
    }
    _viewportController.previewOrbitOrientation(
      yawRadians: view.yawRadians,
      pitchRadians: view.pitchRadians,
    );
  }

  Future<void> _setProjectionModeNow(RenderSceneProjectionMode mode) async {
    final wasGeneratedSection = _activeSectionView != null;
    final previousProjectionMode = _projectionMode;
    if (wasGeneratedSection) {
      await _viewportController.setSectionView(null);
    }
    final scene = _scene;
    final navigationScope = ViewNavigationPolicy.scopeFor(
      mode: mode,
      objectCount: scene?.objectCount ?? 0,
      generatedSection: wasGeneratedSection,
    );
    // A 3D-kind tab (default 3D or a user camera) already owns the isometric
    // projection. Re-resolving the "standard" tab here would silently swap a
    // camera tab back to the default 3D View.
    final activeViewTab = _viewWorkspace.activeTab;
    final keepActiveThreeDTab = mode == RenderSceneProjectionMode.isometric &&
        activeViewTab != null &&
        activeViewTab.kind == OpenedViewKind.threeD;
    final standardTab =
        keepActiveThreeDTab ? null : _standardViewTabForProjection(mode);
    final standardTabId = standardTab?.id;
    final shouldActivateStandardTab =
        standardTabId != null && standardTabId != _activeViewTabId;
    if (_projectionMode == mode && !wasGeneratedSection) {
      if (shouldActivateStandardTab) {
        _updateViewportState(() {
          if (_viewWorkspace.tabById(standardTabId) == null) {
            _viewWorkspace.addTab(standardTab!);
          }
          _activeViewTabId = standardTabId;
        });
      }
      // A nearby-level plan snapshot can still be active even though the
      // selected tab is already 3D/elevation. Re-fetch the intended scope so
      // the roof is not lost when the user returns to the same view tab.
      if (_viewportController.hasNativeGeometry) {
        if (!_hasDeferredProjectDetails || !navigationScope.refreshSceneScope) {
          if (mode != RenderSceneProjectionMode.topDown &&
              !_visibleKinds.contains('roof')) {
            _visibleKinds = {
              ..._visibleKinds,
              ...BimElementRegistry.standard.architecturalKinds,
            };
          }
          await _viewportController.setVisibleKinds(_visibleKinds);
          await _viewportController.setProjectionMode(mode);
          await _viewportController.setDisplayStyle(_displayStyle);
          await _viewportController.fitCamera();
          return;
        }
      }
      final repository = _engineRepository;
      if (_engineBackedMode &&
          repository != null &&
          scene != null &&
          navigationScope.refreshSceneScope) {
        final result = await _sceneViews.setFullSceneRenderScope(
          navigationScope.useFullScene,
        );
        if (navigationScope.useFullScene) {
          _interiorDetailsLoaded = true;
        }
        await _applyLoadResult(
          result,
          sourceLabel: navigationScope.sourceLabel,
        );
        _ensureNavigationScene(result, label: navigationScope.sourceLabel);
      } else {
        // Project Browser can be used after a renderer reload. Reassert the
        // controller state even when the Flutter state already has this mode.
        await _viewportController.setProjectionMode(mode);
      }
      return;
    }

    _updateViewportState(() {
      // A normal plan, elevation, or 3D navigation intentionally leaves the
      // generated section snapshot and reloads the authoritative model view.
      _activeSectionView = null;
      _projectionMode = mode;
      if (shouldActivateStandardTab) {
        if (_viewWorkspace.tabById(standardTabId) == null) {
          _viewWorkspace.addTab(standardTab!);
        }
        _activeViewTabId = standardTabId;
      }
      _statusMessage = mode.statusLabel;
      AppTelemetry.track(
        'view_changed',
        properties: <String, Object?>{'view': mode.name},
      );
      if (mode != RenderSceneProjectionMode.topDown &&
          previousProjectionMode == RenderSceneProjectionMode.topDown) {
        // Transitioning from 2D Plan back to 3D / Elevation: restore full architectural
        // visibility so that roofs and 3D elements are immediately shown.
        if (_usesProjectionDefaultVisibility || !_visibleKinds.contains('roof')) {
          _visibleKinds = {
            ..._visibleKinds,
            ...BimElementRegistry.standard.architecturalKinds,
          };
          _usesProjectionDefaultVisibility = true;
        }
      }
      if (scene != null && _usesProjectionDefaultVisibility) {
        _visibleKinds = _defaultVisibleKindsForProjection(scene);
      } else if (scene != null) {
        _visibleKinds = _sanitizeVisibleKinds(
          visibleKinds: _visibleKinds,
          scene: _sceneForViewport(scene),
        );
      }
      if (scene != null) {
        _visibleKinds = _ensurePlanCoreVisibility(_visibleKinds, scene);
      }
      if (_usesProjectionDefaultDisplayStyle) {
        _displayStyle = _defaultDisplayStyleForProjection();
      }
    });

    final repository = _engineRepository;
    if (_viewportController.backend == RenderSceneViewportBackend.native &&
        _viewportController.hasNativeGeometry) {
      // Native rendering owns projection changes even when the current scene
      // has already been replaced by an engine-owned BIM cache. Do not ask
      // the repository for a JSON scope refresh in that case: the cache owns
      // the full 3D geometry and Flutter only changes projection/visibility.
      // Compatibility RenderScene payloads must fall through to the engine
      // scope reload below. On Android they use the same native PlatformView,
      // but their current scene may still be the nearby +/-1-level snapshot;
      // short-circuiting here made 3D show only two or three floors while all
      // levels remained present in the browser.
      if (mode != RenderSceneProjectionMode.topDown &&
          previousProjectionMode == RenderSceneProjectionMode.topDown) {
        await _viewportController.restoreNativeBimCachePresentation();
        if (_engineBackedMode && repository != null && !_interiorDetailsLoaded) {
          unawaited(() async {
            try {
              final fullResult = await _sceneViews.setFullSceneRenderScope(true);
              if (mounted && _projectionMode.is3D) {
                _interiorDetailsLoaded = true;
                await _applyLoadResult(
                  fullResult,
                  sourceLabel: 'Full 3D scene',
                  preserveViewport: true,
                  nativeGeometryAlreadyLoaded: true,
                );
              }
            } catch (_) {}
          }());
        }
      }
      if (scene != null) {
        await _viewportController.setVisibleKinds(_visibleKinds);
      }
      if (_viewportController.projectionMode != mode) {
        await _viewportController.setProjectionMode(mode);
        if (_activeLevelId != null) {
          await _viewportController.setActiveLevelId(_activeLevelId);
        }
      }
      await _viewportController.setDisplayStyle(_displayStyle);
      await _viewportController.fitCamera();
      return;
    }
    if (_viewportController.hasRetainedNativeScene &&
        mode == RenderSceneProjectionMode.isometric &&
        previousProjectionMode == RenderSceneProjectionMode.topDown) {
      // The full JSON scene is already resident in Filament from the last
      // 3D view. Restore its semantic overlay and switch projection without
      // asking the engine or rebuilding thousands of renderables.
      if (!_visibleKinds.contains('roof')) {
        _visibleKinds = {
          ..._visibleKinds,
          ...BimElementRegistry.standard.architecturalKinds,
        };
      }
      await _viewportController.restoreRetainedNativeScenePresentation();
      await _viewportController.setVisibleKinds(_visibleKinds);
      await _viewportController.setProjectionMode(mode);
      await _viewportController.setDisplayStyle(_displayStyle);
      await _viewportController.fitCamera();
      return;
    }
    if (_engineBackedMode && repository != null) {
      final scope = ViewNavigationPolicy.scopeFor(
        mode: mode,
        objectCount: scene?.objectCount ?? 0,
        generatedSection: wasGeneratedSection,
      );
      if (!scope.refreshSceneScope) {
        if (scene != null && !_viewportController.hasRetainedNativeScene) {
          final retainNativeScene = _viewportController.hasRetainableNativeScene;
          if (mode == RenderSceneProjectionMode.topDown && retainNativeScene) {
            // 2D ga o'tganda katta JSON sahnani qayta jo'natish to'xtatildi.
            // Mavjud native geometriya/kesh va faol qavat orqali ishlaydi.
            await _viewportController.setProjectionMode(mode);
            if (_activeLevelId != null) {
              await _viewportController.setActiveLevelId(_activeLevelId);
            }
            await _viewportController.setVisibleKinds(_visibleKinds);
          } else {
            await _viewportController.updateRenderScene(
              _sceneForViewport(scene),
              preserveNativeGeometry: retainNativeScene,
              syncCompatibilitySceneWithNativeGeometry: false,
              visibleKinds: _visibleKinds,
              payloadProjectionMode: mode,
            );
          }
        } else {
          await _viewportController.setVisibleKinds(_visibleKinds);
        }
        await _viewportController.setProjectionMode(mode);
        await _viewportController.setDisplayStyle(_displayStyle);
        await _viewportController.fitCamera();
        return;
      }
      final result = await _sceneViews.setFullSceneRenderScope(
        scope.useFullScene,
      );
      await _applyLoadResult(
        result,
        sourceLabel: scope.sourceLabel,
      );
      _ensureNavigationScene(result, label: scope.sourceLabel);
      return;
    }

    if (scene != null) {
      await _viewportController.updateRenderScene(_sceneForViewport(scene));
      await _viewportController.setVisibleKinds(_visibleKinds);
    }
    await _viewportController.setProjectionMode(mode);
    await _viewportController.setDisplayStyle(_displayStyle);
    await _viewportController.fitCamera();
  }

  OpenedViewTab? _standardViewTabForProjection(
    RenderSceneProjectionMode mode,
  ) {
    switch (mode) {
      case RenderSceneProjectionMode.topDown:
        final levelId = _activeLevelId;
        if (levelId == null) return null;
        final level = _scene?.levelById(levelId);
        return OpenedViewTab(
          id: ViewWorkspaceStore.floorPlanId(levelId),
          label: '${level?.name ?? 'Level $levelId'} plan',
          kind: OpenedViewKind.floorPlan,
          projectionMode: RenderSceneProjectionMode.topDown,
          levelId: levelId,
        );
      case RenderSceneProjectionMode.isometric:
        return OpenedViewTab(
          id: ViewWorkspaceStore.threeDViewId,
          label: '3D View',
          kind: OpenedViewKind.threeD,
          projectionMode: RenderSceneProjectionMode.isometric,
        );
      case RenderSceneProjectionMode.northElevation:
      case RenderSceneProjectionMode.southElevation:
      case RenderSceneProjectionMode.eastElevation:
      case RenderSceneProjectionMode.westElevation:
        return null;
    }
  }

  Future<void> _activateSectionView(
    RenderSceneSection section,
    RenderSceneLoadResult result,
  ) async {
    if (result.scene == null) {
      _updateViewportState(() {
        _activeSectionView = null;
      });
      await _applyLoadResult(result, sourceLabel: section.name);
      _ensureNavigationScene(result, label: section.name);
      return;
    }

    // A section keeps the authoritative full scene and selects its planar
    // descriptor from the authored line. Set that projection first, then
    // apply the scene once; normal elevation navigation would reload and
    // overwrite this cut view.
    final sectionProjection = projectionModeForSection(section);
    _updateViewportState(() {
      _activeSectionView = section;
      _projectionMode = sectionProjection;
      _statusMessage = 'Opening ${section.name} cut...';
      if (_usesProjectionDefaultDisplayStyle) {
        _displayStyle = _defaultDisplayStyleForProjection();
      }
    });
    await _applyLoadResult(result, sourceLabel: '${section.name} cut');
    await _viewportController.setSectionView(section);
  }

  Future<void> _setOrbitProjectionStyle(
    RenderSceneOrbitProjectionStyle style,
  ) async {
    if (_orbitProjectionStyle == style) {
      return;
    }

    final viewId = _activeViewTabId;
    _updateViewportState(() {
      _orbitProjectionStyle = style;
      _statusMessage = style == RenderSceneOrbitProjectionStyle.perspective
          ? '3D perspective view'
          : '3D orthographic view';
    });

    await _viewportController.setOrbitProjectionStyle(style);
    if (viewId != null) {
      _updateViewPresentation(viewId, orbitProjectionStyle: style);
    }
    await _viewportController.fitCamera();
  }

  Future<void> _setDisplayStyle(RenderSceneDisplayStyle style) async {
    if (_displayStyle == style) {
      return;
    }

    final viewId = _activeViewTabId;
    _updateViewportState(() {
      _displayStyle = style;
      _usesProjectionDefaultDisplayStyle = false;
      _statusMessage = switch (style) {
        RenderSceneDisplayStyle.shaded => 'Shaded display',
        RenderSceneDisplayStyle.solid => 'Solid display',
        RenderSceneDisplayStyle.wireframe => 'Wireframe display',
      };
    });

    await _viewportController.setDisplayStyle(style);
    if (viewId != null) {
      _updateViewPresentation(viewId, displayStyle: style);
    }
  }

  Future<void> _showSectionBoxDialog() async {
    final bounds = _viewportController.sceneBounds;
    if (!bounds.isFinite || _projectionMode.is3D == false) return;
    // Keep the box visibly outside the model, like Revit's Section Box, while
    // padding each axis independently so a tall building does not make the
    // whole cube unnecessarily huge in orbit.
    const marginX = 5.0;
    const marginY = 5.0;
    const marginZ = 5.0;
    final next = _viewportController.hasSectionBox
        ? null
        : RenderSceneBounds(
            min: RenderScenePoint(
              x: bounds.min.x - marginX,
              y: bounds.min.y - marginY,
              z: bounds.min.z - marginZ,
            ),
            max: RenderScenePoint(
              x: bounds.max.x + marginX,
              y: bounds.max.y + marginY,
              z: bounds.max.z + marginZ,
            ),
          );
    await _viewportController.setSectionBox(next);
    if (mounted) {
      _updateViewportState(() => _statusMessage = next == null
          ? '3D Section Box cleared'
          : '3D Section Box active — drag viewport handles');
    }
  }

  Future<void> _showCreateLevelDialog() async {
    final scene = _scene;
    if (scene == null) {
      return;
    }
    final suggestedIndex = scene.levels.length + 1;
    final currentLevel = _activeLevel(scene);
    final defaultElevation = currentLevel == null
        ? 0.0
        : currentLevel.elevationMeters + currentLevel.defaultWallHeightMeters;
    final nameController = TextEditingController(text: 'Level $suggestedIndex');
    final elevationController = TextEditingController(
      text: _projectUnitSettings.formatLength(
        defaultElevation,
        withUnit: false,
      ),
    );
    final heightController = TextEditingController(
      text: _projectUnitSettings.formatLength(
        currentLevel?.defaultWallHeightMeters ??
            _ViewerHomePageState._defaultWallHeightMeters,
        withUnit: false,
      ),
    );

    final payload =
        await showDialog<({String name, double elevation, double wallHeight})>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Create level'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(
                    labelText: 'Name',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                _NumericField(
                  label: 'Elevation (${_projectUnitSettings.lengthSymbol})',
                  controller: elevationController,
                  onChanged: (_) {},
                ),
                _NumericField(
                  label:
                      'Default wall height (${_projectUnitSettings.lengthSymbol})',
                  controller: heightController,
                  onChanged: (_) {},
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final name = nameController.text.trim();
                final elevationDisplay =
                    double.tryParse(elevationController.text.trim());
                final wallHeightDisplay =
                    double.tryParse(heightController.text.trim());
                final elevation = elevationDisplay == null
                    ? null
                    : _projectUnitSettings.toMeters(elevationDisplay);
                final wallHeight = wallHeightDisplay == null
                    ? null
                    : _projectUnitSettings.toMeters(wallHeightDisplay);
                if (name.isEmpty ||
                    elevation == null ||
                    wallHeight == null ||
                    wallHeight <= 0) {
                  return;
                }
                Navigator.of(context).pop((
                  name: name,
                  elevation: elevation,
                  wallHeight: wallHeight,
                ));
              },
              child: const Text('Create'),
            ),
          ],
        );
      },
    );

    if (!mounted || payload == null) {
      return;
    }

    final repository = _engineRepository;
    if (_engineBackedMode && repository != null) {
      final result = await _authoringCommands.createLevel(
        name: payload.name,
        elevationMeters: payload.elevation,
        defaultWallHeightMeters: payload.wallHeight,
      );
      await _applyEngineSceneResult(result, message: 'Level created.');
      return;
    }
    final nextScene = RenderSceneEditor.createLevel(
      scene: scene,
      name: payload.name,
      elevationMeters: payload.elevation,
      defaultWallHeightMeters: payload.wallHeight,
    );
    await _applySceneChange(nextScene, message: 'Level created.');
  }

  Future<void> _showWallLevelConstraintsDialog(RenderSceneObject object) async {
    final repository = _engineRepository;
    final scene = _scene;
    final wallId = object.elementId;
    if (!_engineBackedMode ||
        repository == null ||
        scene == null ||
        wallId == null) {
      _updateViewportState(() {
        _editStatusMessage =
            'Wall level constraints engine-backed mode talab qiladi.';
      });
      return;
    }
    final levels = scene.levels;
    if (levels.isEmpty) {
      return;
    }

    final wallParameters = WallElementParameters.fromObject(object);
    int baseLevelId =
        wallParameters.baseLevelId ?? object.levelId ?? levels.first.levelId;
    int topLevelId = wallParameters.topLevelId ?? 0;
    int heightMode = wallParameters.isTopConnected ? 1 : 0;
    final baseOffsetController = TextEditingController(
      text: _projectUnitSettings.formatLength(
        wallParameters.baseOffsetMeters,
        withUnit: false,
      ),
    );
    final topOffsetController = TextEditingController(
      text: _projectUnitSettings.formatLength(
        wallParameters.topOffsetMeters,
        withUnit: false,
      ),
    );

    final payload = await showDialog<
        ({
          int baseLevelId,
          int topLevelId,
          int heightMode,
          double baseOffset,
          double topOffset
        })>(
      context: context,
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (context, setLocalState) {
            return AlertDialog(
              title: Text('Wall #$wallId levels'),
              content: SizedBox(
                width: 380,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    DropdownButtonFormField<int>(
                      initialValue: baseLevelId,
                      decoration: const InputDecoration(
                        labelText: 'Base level',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: levels
                          .map((level) => DropdownMenuItem<int>(
                                value: level.levelId,
                                child: Text(level.name),
                              ))
                          .toList(growable: false),
                      onChanged: (value) {
                        if (value != null) {
                          setLocalState(() {
                            baseLevelId = value;
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<int>(
                      initialValue: heightMode,
                      decoration: const InputDecoration(
                        labelText: 'Height mode',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: const <DropdownMenuItem<int>>[
                        DropdownMenuItem(value: 0, child: Text('Unconnected')),
                        DropdownMenuItem(value: 1, child: Text('Top level')),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setLocalState(() {
                            heightMode = value;
                            if (heightMode == 0) {
                              topLevelId = 0;
                            }
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<int>(
                      initialValue: topLevelId == 0 ? null : topLevelId,
                      decoration: const InputDecoration(
                        labelText: 'Top level',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: levels
                          .map((level) => DropdownMenuItem<int>(
                                value: level.levelId,
                                child: Text(level.name),
                              ))
                          .toList(growable: false),
                      onChanged: heightMode == 0
                          ? null
                          : (value) {
                              setLocalState(() {
                                topLevelId = value ?? 0;
                              });
                            },
                    ),
                    const SizedBox(height: 8),
                    _NumericField(
                      label:
                          'Base offset (${_projectUnitSettings.lengthSymbol})',
                      controller: baseOffsetController,
                      onChanged: (_) {},
                    ),
                    _NumericField(
                      label:
                          'Top offset (${_projectUnitSettings.lengthSymbol})',
                      controller: topOffsetController,
                      onChanged: (_) {},
                    ),
                  ],
                ),
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () {
                    final baseOffsetDisplay =
                        double.tryParse(baseOffsetController.text.trim());
                    final topOffsetDisplay =
                        double.tryParse(topOffsetController.text.trim());
                    final baseOffset = baseOffsetDisplay == null
                        ? null
                        : _projectUnitSettings.toMeters(baseOffsetDisplay);
                    final topOffset = topOffsetDisplay == null
                        ? null
                        : _projectUnitSettings.toMeters(topOffsetDisplay);
                    if (baseOffset == null ||
                        topOffset == null ||
                        (heightMode == 1 && topLevelId == 0)) {
                      return;
                    }
                    Navigator.of(context).pop((
                      baseLevelId: baseLevelId,
                      topLevelId: topLevelId,
                      heightMode: heightMode,
                      baseOffset: baseOffset,
                      topOffset: topOffset,
                    ));
                  },
                  child: const Text('Apply'),
                ),
              ],
            );
          },
        );
      },
    );

    if (!mounted || payload == null) {
      return;
    }

    final result = await repository.setWallLevelConstraints(
      wallId: wallId,
      baseLevelId: payload.baseLevelId,
      topLevelId: payload.topLevelId,
      baseOffsetMeters: payload.baseOffset,
      topOffsetMeters: payload.topOffset,
      heightMode: payload.heightMode,
    );
    await _applyEngineSceneResult(result,
        message: 'Wall level constraints updated.');
  }

  Future<void> _showOpeningLevelDialog(RenderSceneObject object) async {
    final scene = _scene;
    final repository = _engineRepository;
    final openingId = object.elementId;
    if (scene == null ||
        repository == null ||
        !_engineBackedMode ||
        openingId == null ||
        (object.kindKey != 'door' && object.kindKey != 'window')) {
      _updateViewportState(() {
        _editStatusMessage =
            'Opening level move engine-backed mode talab qiladi.';
      });
      return;
    }
    final levels = scene.levels;
    if (levels.isEmpty) {
      return;
    }
    int selectedLevelId =
        object.levelId ?? _activeLevelId ?? levels.first.levelId;
    final levelOffsetController = TextEditingController(
      text: _projectUnitSettings.formatLength(
        OpeningElementParameters.fromObject(object).levelOffsetMeters,
        withUnit: false,
      ),
    );
    final resultConstraint = await showDialog<({int levelId, double offset})>(
      context: context,
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (context, setLocalState) {
            return AlertDialog(
              title: Text('Move ${prettySceneKind(object.kind)} to level'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  DropdownButtonFormField<int>(
                    initialValue: selectedLevelId,
                    decoration: const InputDecoration(
                      labelText: 'Base level',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: levels
                        .map((level) => DropdownMenuItem<int>(
                              value: level.levelId,
                              child: Text(
                                '${level.name} (${_projectUnitSettings.formatLength(level.elevationMeters)})',
                              ),
                            ))
                        .toList(growable: false),
                    onChanged: (value) {
                      if (value != null) {
                        setLocalState(() {
                          selectedLevelId = value;
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: levelOffsetController,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText:
                          'Offset from level (${_projectUnitSettings.lengthSymbol})',
                      helperText:
                          'Enter the offset in ${_projectUnitSettings.lengthSymbol}.',
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () {
                    final offsetDisplay =
                        double.tryParse(levelOffsetController.text);
                    if (offsetDisplay == null) {
                      return;
                    }
                    final offset = _projectUnitSettings.toMeters(offsetDisplay);
                    Navigator.of(context).pop(
                      (levelId: selectedLevelId, offset: offset),
                    );
                  },
                  child: const Text('Apply'),
                ),
              ],
            );
          },
        );
      },
    );

    levelOffsetController.dispose();
    if (!mounted || resultConstraint == null) {
      return;
    }

    final result = await repository.setOpeningLevelConstraint(
      openingId: openingId,
      levelId: resultConstraint.levelId,
      levelOffsetMeters: resultConstraint.offset,
    );
    await _applyEngineSceneResult(
      result,
      message:
          '${prettySceneKind(object.kind)} ${scene.levelById(resultConstraint.levelId)?.name ?? 'level'} + ${_projectUnitSettings.formatLength(resultConstraint.offset)} ga biriktirildi.',
    );
  }

  Future<void> _showEditLevelDialog(RenderSceneLevel level) async {
    final scene = _scene;
    final repository = _engineRepository;
    if (scene == null || !_engineBackedMode || repository == null) {
      _updateViewportState(() {
        _editStatusMessage = 'Level edit engine-backed mode talab qiladi.';
      });
      return;
    }

    final nameController = TextEditingController(text: level.name);
    final elevationController = TextEditingController(
        text: _projectUnitSettings.formatLength(level.elevationMeters,
            withUnit: false));
    final heightController = TextEditingController(
      text: _projectUnitSettings.formatLength(
        level.defaultWallHeightMeters,
        withUnit: false,
      ),
    );

    final payload =
        await showDialog<({String name, double elevation, double wallHeight})>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: Text('Edit ${level.name}'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(
                    labelText: 'Name',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                _NumericField(
                  label: 'Elevation (${_projectUnitSettings.lengthSymbol})',
                  controller: elevationController,
                  onChanged: (_) {},
                ),
                _NumericField(
                  label:
                      'Default wall height (${_projectUnitSettings.lengthSymbol})',
                  controller: heightController,
                  onChanged: (_) {},
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final name = nameController.text.trim();
                final elevationDisplay =
                    double.tryParse(elevationController.text.trim());
                final wallHeightDisplay =
                    double.tryParse(heightController.text.trim());
                final elevation = elevationDisplay == null
                    ? null
                    : _projectUnitSettings.toMeters(elevationDisplay);
                final wallHeight = wallHeightDisplay == null
                    ? null
                    : _projectUnitSettings.toMeters(wallHeightDisplay);
                if (name.isEmpty ||
                    elevation == null ||
                    wallHeight == null ||
                    wallHeight <= 0) {
                  return;
                }
                Navigator.of(context).pop((
                  name: name,
                  elevation: elevation,
                  wallHeight: wallHeight,
                ));
              },
              child: const Text('Apply'),
            ),
          ],
        );
      },
    );

    if (!mounted || payload == null) {
      return;
    }

    final result = await repository.updateLevel(
      levelId: level.levelId,
      name: payload.name,
      elevationMeters: payload.elevation,
      defaultWallHeightMeters: payload.wallHeight,
    );
    await _applyEngineSceneResult(
      result,
      message: '${payload.name} updated.',
    );
  }

  Future<void> _moveSelectedLevelElevation(
    RenderSceneLevel level,
    String value,
  ) async {
    final elevation = double.tryParse(value.trim());
    if (elevation == null) {
      _updateViewportState(() {
        _editStatusMessage = 'Enter a valid elevation.';
      });
      return;
    }
    if ((elevation - level.elevationMeters).abs() < 0.0001) {
      return;
    }
    final repository = _engineRepository;
    if (_engineBackedMode && repository != null) {
      final result = await _authoringCommands.moveLevelElevation(
        levelId: level.levelId,
        elevationMeters: elevation,
      );
      final updated = result.scene?.levelById(level.levelId);
      if (updated == null ||
          (updated.elevationMeters - elevation).abs() > 0.0001) {
        _updateViewportState(() {
          _editStatusMessage =
              'The engine did not return the level elevation: ${result.errors.join(' ')}';
        });
        return;
      }
      await _applyEngineSceneResult(
        result,
        message:
            '${level.name} elevation: ${_projectUnitSettings.formatLength(elevation)}.',
      );
      return;
    }

    // Mac development fallback must remain editable when the native dylib is
    // unavailable; otherwise the UI accepts input but the scene can never move.
    final scene = _scene;
    if (scene == null) {
      return;
    }
    final nextScene = RenderSceneEditor.setLevelElevation(
      scene: scene,
      levelId: level.levelId,
      elevationMeters: elevation,
    );
    await _applySceneChange(
      nextScene,
      message:
          '${level.name} elevation: ${_projectUnitSettings.formatLength(elevation)}.',
      authoritative: true,
    );
  }

  Future<void> _setSelectedObjectLevelLock(
    RenderSceneObject object,
    bool locked,
  ) async {
    final scene = _scene;
    if (scene == null) {
      return;
    }
    final repository = _engineRepository;
    final elementId = object.elementId;
    if (_engineBackedMode &&
        repository != null &&
        elementId != null &&
        (object.kindKey == 'door' || object.kindKey == 'window')) {
      final result = await repository.setOpeningLevelLock(
        openingId: elementId,
        locked: locked,
      );
      await _applyEngineSceneResult(
        result,
        message: locked
            ? '${prettySceneKind(object.kind)} levelga lock qilindi.'
            : '${prettySceneKind(object.kind)} leveldan unlock qilindi.',
      );
      return;
    }
    if (_engineBackedMode && repository != null && object.kindKey == 'wall') {
      _updateViewportState(() {
        _editStatusMessage =
            'Wall level locking will be connected to the constraint Inspector in a later engine mode.';
      });
      return;
    }
    final nextScene = RenderSceneEditor.setElementLevelLock(
      scene: scene,
      object: object,
      locked: locked,
    );
    await _applySceneChange(
      nextScene,
      message: locked
          ? '${prettySceneKind(object.kind)} levelga lock qilindi.'
          : '${prettySceneKind(object.kind)} leveldan unlock qilindi.',
    );
  }

  Future<void> _showImportModal() async {
    final choice = await ImportActionModal.show(
      context,
      hasActiveProject: _scene != null,
    );
    if (!mounted || choice == null) return;

    switch (choice) {
      case ImportActionChoice.model3D:
        await _importIfc();
      case ImportActionChoice.cadAddToProject:
        await _addCadDrawingToProject();
      case ImportActionChoice.cadOpenProject:
        await _openCadAsProject();
      case ImportActionChoice.imageAddToProject:
        await _addImageUnderlayToProject();
      case ImportActionChoice.imageOpenProject:
        await _openImageAsProject();
    }
  }

  Future<void> _openCadAsProject() async {
    if (_workspaceBusy) return;
    try {
      const typeGroup = XTypeGroup(
        label: 'AutoCAD DWG / DXF chizma',
        extensions: <String>['dwg', 'dxf'],
        mimeTypes: <String>['*/*'],
      );
      final file = await openFile(acceptedTypeGroups: <XTypeGroup>[typeGroup]);
      if (file == null || !mounted) return;
      await _loadIfcPath(file.path, projectName: file.name);
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _loadError = error.toString();
        _statusMessage = 'CAD faylini ochishda xatolik.';
      });
    }
  }

  Future<void> _addCadDrawingToProject() async {
    final session = _engineRepository;
    final scene = _scene;
    if (!_engineBackedMode || session == null || scene == null || _workspaceBusy) {
      return;
    }

    try {
      const typeGroup = XTypeGroup(
        label: 'AutoCAD DWG / DXF chizma',
        extensions: <String>['dwg', 'dxf'],
        mimeTypes: <String>['*/*'],
      );
      final file = await openFile(acceptedTypeGroups: <XTypeGroup>[typeGroup]);
      if (file == null || !mounted) return;

      _updateViewportState(() {
        _isBusy = true;
        _loadError = null;
        _statusMessage = 'Reading ${file.name}...';
      });

      final bytes = await File(file.path).readAsBytes();
      final drawing = CadDrawingParser.parseBytes(bytes, name: file.name);
      final meshData = drawing.toTriangulatedMesh();
      final rawVerts = meshData['vertices'] as List<List<double>>;
      final vertices = rawVerts
          .map((v) => RenderScenePoint(x: v[0], y: v[1], z: v[2]))
          .toList(growable: false);
      final indices = meshData['indices'] as List<int>;

      final activeLevelId = _activeLevelId ??
          (scene.levels.isNotEmpty ? scene.levels.first.levelId : 1);

      final result = await session.createFamilyProxy(
        name: 'CAD: ${file.name}',
        levelId: activeLevelId,
        position: RenderScenePoint(x: drawing.center.x, y: drawing.center.y, z: 0.0),
        widthMeters: drawing.width,
        depthMeters: drawing.depth,
        heightMeters: drawing.height,
        vertices: vertices,
        indices: indices,
      );

      final createdId = session.lastCreatedElementId;

      await _applyEngineSceneResult(
        result,
        message: 'CAD chizmasi (${file.name}) joriy qavatga qo\'shildi.',
        revealElementId: createdId,
        selectElementId: createdId,
      );
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _loadError = error.toString();
        _statusMessage = 'CAD chizmasini qo\'shishda xatolik.';
      });
    } finally {
      if (mounted) _updateViewportState(() => _isBusy = false);
    }
  }

  Future<void> _openImageAsProject() async {
    if (_workspaceBusy) return;
    try {
      const typeGroup = XTypeGroup(
        label: 'Taglik rasm (PNG, JPG, BMP)',
        extensions: <String>['png', 'jpg', 'jpeg', 'webp', 'bmp'],
        mimeTypes: <String>['image/*', '*/*'],
      );
      final file = await openFile(acceptedTypeGroups: <XTypeGroup>[typeGroup]);
      if (file == null || !mounted) return;
      await _loadIfcPath(file.path, projectName: file.name);
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _loadError = error.toString();
        _statusMessage = 'Rasmni ochishda xatolik.';
      });
    }
  }

  Future<void> _addImageUnderlayToProject() async {
    final session = _engineRepository;
    final scene = _scene;
    if (!_engineBackedMode || session == null || scene == null || _workspaceBusy) {
      return;
    }

    try {
      const typeGroup = XTypeGroup(
        label: 'Taglik rasm (PNG, JPG, BMP)',
        extensions: <String>['png', 'jpg', 'jpeg', 'webp', 'bmp'],
        mimeTypes: <String>['image/*', '*/*'],
      );
      final file = await openFile(acceptedTypeGroups: <XTypeGroup>[typeGroup]);
      if (file == null || !mounted) return;

      _updateViewportState(() {
        _isBusy = true;
        _loadError = null;
        _statusMessage = 'Reading ${file.name}...';
      });

      final bytes = await File(file.path).readAsBytes();
      final dimensions = ImageModelImportAdapter.extractDimensions(bytes);
      final pWidth = dimensions.$1;
      final pHeight = dimensions.$2;

      const targetWidth = 10.0;
      final targetDepth = (pWidth > 0 && pHeight > 0)
          ? targetWidth * (pHeight / pWidth)
          : 7.5;

      const halfW = targetWidth * 0.5;
      final halfD = targetDepth * 0.5;
      final vertices = <RenderScenePoint>[
        RenderScenePoint(x: -halfW, y: -halfD, z: 0.0),
        RenderScenePoint(x: halfW, y: -halfD, z: 0.0),
        RenderScenePoint(x: halfW, y: halfD, z: 0.0),
        RenderScenePoint(x: -halfW, y: halfD, z: 0.0),
      ];
      final indices = <int>[0, 1, 2, 0, 2, 3];

      final activeLevelId = _activeLevelId ??
          (scene.levels.isNotEmpty ? scene.levels.first.levelId : 1);

      await UnderlayImageCache.registerBytes(file.path, bytes);

      final result = await session.createFamilyProxy(
        name: 'Image: ${file.name}',
        levelId: activeLevelId,
        position: const RenderScenePoint(x: 0.0, y: 0.0, z: 0.0),
        widthMeters: targetWidth,
        depthMeters: targetDepth,
        heightMeters: 0.01,
        vertices: vertices,
        indices: indices,
      );

      final createdId = session.lastCreatedElementId;

      await _applyEngineSceneResult(
        result,
        message: 'Taglik rasm (${file.name}) joriy qavatga joylashtirildi (${targetWidth.toStringAsFixed(1)}m x ${targetDepth.toStringAsFixed(1)}m).',
        revealElementId: createdId,
        selectElementId: createdId,
      );
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _loadError = error.toString();
        _statusMessage = 'Rasmni taglik sifatida qo\'shishda xatolik.';
      });
    } finally {
      if (mounted) _updateViewportState(() => _isBusy = false);
    }
  }

  Future<void> _copySelectedElements() async {
    final scene = _scene;
    if (scene == null) return;
    final selectedIds = _viewportController.selectedElementIds
        .map((id) => int.tryParse(id))
        .whereType<int>()
        .toList();
    if (selectedIds.isEmpty) return;

    _clipboard.copySelection(
      elementIds: selectedIds,
      scene: scene,
      activeLevelId: _activeLevelId,
    );

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Nusxalandi: ${_clipboard.data?.summaryUz}'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _showLevelManagerDialog() async {
    final scene = _scene;
    if (scene == null) return;
    await LevelManagerDialog.show(
      context: context,
      scene: scene,
      activeLevelId: _activeLevelId,
      commands: _authoringCommands,
      units: _projectUnitSettings,
      onSceneUpdated: (result, message) async {
        await _applyEngineSceneResult(result, message: message);
      },
      onSelectActiveLevel: (levelId) => _setActiveLevel(levelId),
    );
  }

  Future<void> _duplicateActiveLevelWithContents({int? sourceLevelId}) async {
    final scene = _scene;
    final levelId = sourceLevelId ?? _activeLevelId;
    if (scene == null || levelId == null) return;
    final srcLevel = scene.levelById(levelId);
    if (srcLevel == null) return;

    _updateViewportState(() => _isBusy = true);
    try {
      final result = await LevelQuickActions.duplicateLevelWithContents(
        scene: scene,
        sourceLevelId: levelId,
        authoringCommands: _authoringCommands,
      );
      if (result != null && result.scene != null) {
        final newLevel = result.scene!.levels.last;
        await _applyEngineSceneResult(
          result,
          message: '${srcLevel.name} nusxalandi va yangi qavat (${newLevel.name}) yaratildi.',
        );
        _setActiveLevel(newLevel.levelId);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Qavat nusxalashda xatolik: $e'),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
      }
    } finally {
      if (mounted) _updateViewportState(() => _isBusy = false);
    }
  }

  Future<void> _copyActiveLevel() async {
    final scene = _scene;
    final levelId = _activeLevelId;
    if (scene == null || levelId == null) return;

    _clipboard.copyEntireLevel(levelId: levelId, scene: scene);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Qavat nusxalandi: ${_clipboard.data?.summaryUz}'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _pasteToSelectedLevels() async {
    final scene = _scene;
    final clipData = _clipboard.data;
    if (scene == null || clipData == null || !clipData.hasData || scene.levels.isEmpty) {
      return;
    }

    final targetLevels = await PasteToLevelsDialog.show(
      context: context,
      clipboardData: clipData,
      levels: scene.levels,
      units: _projectUnitSettings,
    );

    if (targetLevels == null || targetLevels.isEmpty) return;

    _updateViewportState(() => _isBusy = true);
    try {
      final RenderSceneLoadResult result;
      if (clipData.isEntireLevel && clipData.sourceLevelId != null) {
        result = await _authoringCommands.copyLevelElements(
          sourceLevelId: clipData.sourceLevelId!,
          targetLevelIds: targetLevels,
        );
      } else {
        result = await _authoringCommands.copyElementsToLevels(
          elementIds: clipData.elementIds,
          targetLevelIds: targetLevels,
        );
      }

      await _applyEngineSceneResult(
        result,
        message: '${targetLevels.length} ta qavatga muvaffaqiyatli nusxalandi.',
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${targetLevels.length} ta qavatga nusxalash yakunlandi.',
            ),
            backgroundColor: Colors.green.shade800,
            duration: const Duration(seconds: 3),
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _loadError = error.toString();
        _statusMessage = 'Qavatlarga nusxalashda xatolik yuz berdi.';
      });
    } finally {
      if (mounted) _updateViewportState(() => _isBusy = false);
    }
  }

  Future<void> _showSelectByCategoryDialog() async {
    final scene = _scene;
    if (scene == null) return;

    final selectedIds = await SelectByCategoryDialog.show(
      context: context,
      scene: scene,
      activeLevelId: _activeLevelId,
      currentSelectedIds: _viewportController.selectedElementIds,
    );

    if (selectedIds != null) {
      await _viewportController.selectElements(selectedIds);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${selectedIds.length} ta element belgilandi.'),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  }

  Future<void> _selectElementsByKind(String kind) async {
    final scene = _scene;
    if (scene == null) return;
    final matching = <String>{};
    for (final obj in scene.objects) {
      if (obj.selectable &&
          obj.elementId != null &&
          obj.kind.toLowerCase() == kind.toLowerCase()) {
        if (_activeLevelId == null || obj.levelId == _activeLevelId) {
          matching.add(obj.elementId.toString());
        }
      }
    }
    if (matching.isEmpty) {
      for (final obj in scene.objects) {
        if (obj.selectable &&
            obj.elementId != null &&
            obj.kind.toLowerCase() == kind.toLowerCase()) {
          matching.add(obj.elementId.toString());
        }
      }
    }
    if (matching.isNotEmpty) {
      await _viewportController.selectElements(matching);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${matching.length} ta $kind belgilandi.'),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  }
}

double _shortestOrbitAngleDelta(double from, double to) {
  var delta = (to - from) % (math.pi * 2.0);
  if (delta > math.pi) delta -= math.pi * 2.0;
  if (delta <= -math.pi) delta += math.pi * 2.0;
  return delta;
}
