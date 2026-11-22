part of 'viewer_app.dart';

extension _ViewerProjectStagedLoading on _ViewerHomePageState {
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

                if (!_canCommitStagedLoad(
                  session: session,
                  generation: generation,
                  expectedSceneDataRevision: expectedSceneDataRevision,
                )) {
                  return;
                }

                final bridgeReady =
                    await _viewportController.waitForNativeBridge();
                if (!_canCommitStagedLoad(
                  session: session,
                  generation: generation,
                  expectedSceneDataRevision: expectedSceneDataRevision,
                )) {
                  return;
                }
                if (bridgeReady && mounted) {
                  final payload = await _viewportController.prepareNativeBimCache(
                    sourceIfcPath: sourceKey,
                    cachePath: cachePath,
                  );
                  if (!_canCommitStagedLoad(
                    session: session,
                    generation: generation,
                    expectedSceneDataRevision: expectedSceneDataRevision,
                  )) {
                    return;
                  }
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

}
