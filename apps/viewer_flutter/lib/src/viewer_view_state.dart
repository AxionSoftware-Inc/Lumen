// ignore_for_file: unused_element, unused_element_parameter

part of 'viewer_app.dart';

extension _ViewerViewState on _ViewerHomePageState {
  ViewerViewportScenePolicy get _viewportScenePolicy =>
      ViewerViewportScenePolicy(
        projectionMode: _projectionMode,
        activeLevelId: _activeLevelId,
        planViewRangeMeters: _planViewRangeMeters,
      );

  Set<String> _sanitizeVisibleKinds({
    required Set<String> visibleKinds,
    required RenderScene scene,
  }) =>
      _viewportScenePolicy.sanitizeVisibleKinds(
        visibleKinds: visibleKinds,
        scene: scene,
      );

  int? _resolveInitialLevelId(RenderScene scene, {int? preferred}) =>
      _viewportScenePolicy.resolveInitialLevelId(
        scene,
        preferred: preferred,
      );

  RenderScene _sceneForViewport(RenderScene scene) =>
      _viewportScenePolicy.sceneForViewport(scene);

  Set<String> _defaultVisibleKindsForProjection(RenderScene scene) {
    final defaults = _viewportScenePolicy.defaultVisibleKinds(scene);
    if (!_stagedProjectLoading || _interiorDetailsLoaded) return defaults;
    return LargeProjectLoadPolicy.initialKinds(scene, defaults);
  }

  Set<String> _ensurePlanCoreVisibility(Set<String> kinds, RenderScene scene) =>
      _viewportScenePolicy.ensurePlanCoreVisibility(kinds, scene);

  RenderSceneDisplayStyle _defaultDisplayStyleForProjection() =>
      _viewportScenePolicy.defaultDisplayStyle;

  RenderSceneLevel? _activeLevel(RenderScene? scene) =>
      _viewportScenePolicy.activeLevel(scene);

  double _activeLevelElevation(RenderScene? scene) =>
      _viewportScenePolicy.activeLevelElevation(scene);

  double _activeLevelDefaultWallHeight(RenderScene? scene) =>
      _viewportScenePolicy.activeLevelDefaultWallHeight(
        scene,
        fallbackMeters: _ViewerHomePageState._defaultWallHeightMeters,
      );

  RenderSceneLevel? _pickLevelAtElevation(
    RenderScene scene,
    RenderScenePoint? modelPoint, {
    double toleranceMeters = 1.4,
  }) =>
      _viewportScenePolicy.pickLevelAtElevation(
        scene,
        modelPoint,
        toleranceMeters: toleranceMeters,
      );

  RenderSceneLevel? _nextHigherLevel(RenderScene scene, int baseLevelId) =>
      _viewportScenePolicy.nextHigherLevel(scene, baseLevelId);

  Future<void> _attachWallToActiveLevel(
    RenderSceneObject object, {
    required bool constrainToNextLevel,
  }) async {
    final scene = _scene;
    final repository = _engineRepository;
    final wallId = object.elementId;
    final activeLevelId = _activeLevelId;
    if (scene == null ||
        repository == null ||
        !_engineBackedMode ||
        wallId == null ||
        activeLevelId == null ||
        object.kindKey != 'wall') {
      _updateViewportState(() {
        _editStatusMessage =
            'Wall attachment requires engine mode and an active level.';
      });
      return;
    }

    final nextLevel =
        constrainToNextLevel ? _nextHigherLevel(scene, activeLevelId) : null;
    if (constrainToNextLevel && nextLevel == null) {
      _updateViewportState(() {
        _editStatusMessage =
            'No level above the active level was found for the top constraint.';
      });
      return;
    }

    final parameters = WallElementParameters.fromObject(object);
    final result = await repository.setWallLevelConstraints(
      wallId: wallId,
      baseLevelId: activeLevelId,
      topLevelId: nextLevel?.levelId ?? 0,
      baseOffsetMeters: parameters.baseOffsetMeters,
      topOffsetMeters: parameters.topOffsetMeters,
      heightMode: constrainToNextLevel ? 1 : 0,
    );
    await _applyEngineSceneResult(
      result,
      message: constrainToNextLevel
          ? 'Wall active levelga biriktirildi, top ${nextLevel?.name}ga constraint qilindi.'
          : 'Wall active levelga biriktirildi.',
    );
  }

  Future<void> _flipWall(RenderSceneObject object) async {
    final wallId = object.elementId;
    if (wallId == null || object.kindKey != 'wall') return;
    try {
      final repository = _engineRepository;
      if (_engineBackedMode && repository != null) {
        final result = await _authoringCommands.flipWall(wallId: wallId);
        await _applyEngineSceneResult(result, message: 'Wall orientation flipped.');
      } else {
        final start = RenderSceneEditor.wallStartPoint(object);
        final end = RenderSceneEditor.wallEndPoint(object);
        if (start != null && end != null && _scene != null) {
          final nextScene = RenderSceneEditor.setWallAxis(
            scene: _scene!,
            wall: object,
            start: end,
            end: start,
          );
          await _applySceneChange(nextScene, message: 'Wall orientation flipped.');
        }
      }
    } catch (e) {
      _updateViewportState(() {
        _editStatusMessage = 'Flip wall failed: $e';
      });
    }
  }

  Future<void> _toggleWallJoin(RenderSceneObject object) async {
    final wallId = object.elementId;
    if (wallId == null || object.kindKey != 'wall') return;
    final disallowStart = object.metadata['disallow_join_start'] == 'true' ||
        object.metadata['disallow_join_start'] == true;
    final disallowEnd = object.metadata['disallow_join_end'] == 'true' ||
        object.metadata['disallow_join_end'] == true;
    final currentlyDisallowed = disallowStart || disallowEnd;
    final newStartAllowed = currentlyDisallowed;
    final newEndAllowed = currentlyDisallowed;
    try {
      final repository = _engineRepository;
      if (_engineBackedMode && repository != null) {
        final result = await _authoringCommands.setWallJoinAllowed(
          wallId: wallId,
          startAllowed: newStartAllowed,
          endAllowed: newEndAllowed,
        );
        await _applyEngineSceneResult(
          result,
          message: newStartAllowed
              ? 'Wall joins allowed (rejoined).'
              : 'Wall joins disallowed (unjoined).',
        );
      }
    } catch (e) {
      _updateViewportState(() {
        _editStatusMessage = 'Wall join toggle failed: $e';
      });
    }
  }

  Future<void> _setActiveLevel(int? levelId) {
    if (!mounted || _workspaceBusy) return Future<void>.value();
    return _runViewNavigation(() => _setActiveLevelNow(levelId));
  }

  Future<void> _setActiveLevelNow(
    int? levelId, {
    RenderSceneProjectionMode? targetProjectionMode,
  }) async {
    final initialScene = _scene;
    final effectiveMode = targetProjectionMode ?? _projectionMode;
    final nativeCacheActive = _viewportController.hasNativeGeometry;
    final retainedNativeSceneActive =
        _viewportController.hasRetainableNativeScene;
    final wasGeneratedSection = _activeSectionView != null;
    if (initialScene == null ||
        levelId == null ||
        (_activeLevelId == levelId &&
            !wasGeneratedSection &&
            _projectionMode == effectiveMode)) {
      return;
    }

    // The active level is authoring/navigation state. Without a native cache,
    // keep the authoritative full-building scene instead of promoting the
    // engine's level-scoped snapshot. The cache path is handled separately
    // below because its complete geometry remains resident natively.
    var authoritativeScene = initialScene;
    if (wasGeneratedSection) {
      _updateViewportState(() => _activeSectionView = null);
      await _viewportController.setSectionView(null);
    }

    final repository = _engineRepository;
    if (_engineBackedMode && repository != null) {
      final levelResult = await _sceneViews.activateLevel(levelId);
      if (!mounted) return;
      if (levelResult.scene == null) {
        final detail = levelResult.errors.isEmpty
            ? 'The engine returned an empty RenderScene.'
            : levelResult.errors.join('\n');
        debugPrint('[Viewer] Level $levelId activation warning: $detail');
        _engineLoadDiagnostic = detail;
        authoritativeScene = initialScene;
      } else if (nativeCacheActive ||
          levelResult.scene!.objects.length >= initialScene.objects.length) {
        authoritativeScene = levelResult.scene!;
      } else {
        // Restore render scope immediately after the engine has accepted the
        // active authoring level. Without the native cache, `_scene` must stay
        // complete so a later 3D transition cannot lose distant floors.
        final fullResult = await _sceneViews.setFullSceneRenderScope(true);
        if (!mounted) return;
        if (fullResult.scene != null) {
          authoritativeScene = fullResult.scene!;
        } else {
          // Preserve the previous known-full scene rather than promoting the
          // temporary level snapshot. Surface the engine warning without
          // corrupting presentation state.
          _engineLoadDiagnostic = fullResult.errors.isEmpty
              ? 'Full-building render scope returned no scene.'
              : fullResult.errors.join('\n');
        }
      }
    }

    final mergedScene = _mergeCustomizationsIntoScene(authoritativeScene);
    final level = mergedScene.levelById(levelId) ??
        initialScene.levelById(levelId);
    _updateViewportState(() {
      _scene = mergedScene;
      _activeLevelId = levelId;
      _projectionMode = effectiveMode;
      _draftFloorTopElevationMeters = level?.elevationMeters ?? 0.0;
      _draftSurfaceHeightMeters = level?.defaultWallHeightMeters ??
          _ViewerHomePageState._defaultWallHeightMeters;
      _statusMessage = level == null
          ? 'Active level changed.'
          : '${level.name} · active level';
      if (_usesProjectionDefaultVisibility) {
        _visibleKinds = _defaultVisibleKindsForProjection(mergedScene);
      } else {
        _visibleKinds = _sanitizeVisibleKinds(
          visibleKinds: _visibleKinds,
          scene: _sceneForViewport(mergedScene),
        );
      }
      if (_usesProjectionDefaultDisplayStyle) {
        _displayStyle = _defaultDisplayStyleForProjection();
      }
    });

    await _viewportController.setActiveLevelId(levelId);
    // The native cache keeps the complete 3D geometry resident while the
    // compatibility snapshot supplies only the active plan's semantic layer.
    // Non-cache projects retain the full-scene invariant above.
    await _viewportController.updateRenderScene(
      _sceneForViewport(mergedScene),
      resetView: true,
      preserveNativeGeometry: nativeCacheActive || retainedNativeSceneActive,
      syncCompatibilitySceneWithNativeGeometry:
          nativeCacheActive || retainedNativeSceneActive,
      payloadProjectionMode: effectiveMode,
    );
    await _viewportController.setVisibleKinds(_visibleKinds);
    await _viewportController.setProjectionMode(effectiveMode);
    await _viewportController.setOrbitProjectionStyle(_orbitProjectionStyle);
    await _viewportController.setDisplayStyle(_displayStyle);
    await _viewportController.selectElement(null);
    await _viewportController.highlightElement(null);
    await _viewportController.fitCamera();
  }
}
