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
            // 2D ga o'tganda native geometriya/kesh saqlanadi, lekin controller'dagi
            // sahna 2D qavat filtriga mos yangilanadi.
            await _viewportController.updateRenderScene(
              _sceneForViewport(scene),
              preserveNativeGeometry: true,
              syncCompatibilitySceneWithNativeGeometry: true,
              visibleKinds: _visibleKinds,
              payloadProjectionMode: mode,
            );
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
