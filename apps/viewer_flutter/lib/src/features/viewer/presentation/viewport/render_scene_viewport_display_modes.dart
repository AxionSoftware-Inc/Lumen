part of 'render_scene_viewport_controller.dart';

extension _RenderSceneViewportDisplayModes on RenderSceneViewportController {
  Future<void> _setVisibleKinds(Set<String> kinds) async {
    _visibleKinds = kinds;
    _notifyViewportListeners();
    await _invokeLatest('setVisibleKinds', kinds.toList());
  }

  Future<void> _setProjectionMode(RenderSceneProjectionMode mode) async {
    if (_projectionMode == mode) {
      return;
    }

    final previousMode = _projectionMode;
    _projectionMode = mode;
    if (mode.is3D && previousMode.isElevation) {
      final sourceSpec = previousMode.spec;
      if (sourceSpec.orbitYawRadians != null) {
        _orbitYawRadians = sourceSpec.orbitYawRadians!;
      }
      if (sourceSpec.orbitPitchRadians != null) {
        _orbitPitchRadians = sourceSpec.orbitPitchRadians!;
      }
    }

    _notifyViewportListeners();
    if (_backend == RenderSceneViewportBackend.native && _channel != null) {
      await _runNativeBridgeBatch<void>(() async {
        await _invokeNow('setProjectionMode', _projectionMode.name);
        if (mode.isPlanar || (mode.is3D && previousMode.isElevation)) {
          await _invokeNow('setCamera', _nativeCameraPayload());
        }
      });
    }
  }

  Future<void> _setOrbitOrientation({
    required double yawRadians,
    required double pitchRadians,
  }) async {
    if (_projectionMode != RenderSceneProjectionMode.isometric) {
      await setProjectionMode(RenderSceneProjectionMode.isometric);
    }

    _orbitYawRadians = yawRadians;
    _orbitPitchRadians = pitchRadians.clamp(
      -math.pi / 2.0 + 0.12,
      math.pi / 2.0 - 0.12,
    );
    _notifyViewportListeners();
    // ViewCube selections are discrete navigation actions. Send this camera
    // immediately instead of waiting for the next frame's coalesced gesture
    // sync, so the native 3D model follows the cube without a stale frame.
    await _runNativeBridgeBatch<void>(
      () => _invokeNow(
        'setCamera',
        _nativeCameraPayload(forceOrbitCamera: true),
      ),
    );
  }

  /// Applies one live ViewCube drag sample without entering the serialized
  /// discrete-navigation queue. Android's native viewport receives the
  /// newest value once per Flutter frame; the fallback renderer gets a
  /// coalesced notification as well. This is the same camera state used by
  /// the viewport orbit, so the cube is only a second control surface.
  void _previewOrbitOrientation({
    required double yawRadians,
    required double pitchRadians,
  }) {
    if (_disposed) return;
    final projectionChanged =
        _projectionMode != RenderSceneProjectionMode.isometric;
    if (projectionChanged) {
      _projectionMode = RenderSceneProjectionMode.isometric;
    }
    _orbitYawRadians = yawRadians;
    _orbitPitchRadians = pitchRadians.clamp(
      -math.pi / 2.0 + 0.12,
      math.pi / 2.0 - 0.12,
    );

    if (defaultTargetPlatform == TargetPlatform.android &&
        _backend == RenderSceneViewportBackend.native) {
      // Native Filament already owns the live scene. Only the ViewCube needs
      // a lightweight Flutter invalidation; rebuilding the whole viewport
      // for every pointer sample would reintroduce orbit hitching.
      _cameraChanges.value++;
    } else {
      _scheduleCameraNotification();
    }
    if (projectionChanged) {
      _notifyViewportListeners();
    }
    // ViewCube drag is the same orbit camera as the viewport, but it is an
    // external control surface. If the native viewport was orbited just
    // before the cube drag, Android keeps its native gesture camera active
    // and would otherwise ignore this shared camera state.
    _scheduleNativeCameraSync(forceOrbitCamera: true);
  }

  /// Resynchronizes viewport state, camera transforms, and triggers an
  /// immediate native/fallback render pass. Call after returning from dialogs,
  /// modal sheets, app resume, or tool transitions.
  Future<void> _resyncViewport() async {
    if (_disposed) return;
    _cameraChanges.value++;
    _scheduleCameraNotification();
    _scheduleNativeCameraSync(forceOrbitCamera: true);
    if (_backend == RenderSceneViewportBackend.native && _channel != null) {
      await _invokeNow('requestRender');
    }
  }

  Future<void> _setOrbitProjectionStyle(
    RenderSceneOrbitProjectionStyle style,
  ) async {
    if (_orbitProjectionStyle == style) {
      return;
    }

    _orbitProjectionStyle = style;
    _notifyViewportListeners();
    await _invokeLatest('setOrbitProjectionStyle', style.name);
  }

  Future<void> _setDisplayStyle(RenderSceneDisplayStyle style) async {
    if (_displayStyle == style) {
      return;
    }

    _displayStyle = style;
    _notifyViewportListeners();
    await _invokeLatest('setDisplayStyle', style.name);
  }

  Future<void> _setViewportTheme(RenderSceneViewportTheme theme) async {
    if (_viewportTheme == theme) return;
    _viewportTheme = theme;
    _notifyViewportListeners();
    await _invokeLatest('setViewportTheme', theme.name);
  }

  /// Native ClipVolume for the live 3D viewport. It clips render triangles
  /// only; the document and quantity model remain whole and authoritative.
  Future<void> _setSectionBox(RenderSceneBounds? bounds) async {
    _sectionBox = bounds;
    if (bounds != null) _sectionView = null;
    _notifyViewportListeners();
    await _invokeLatest('setSectionBox', <String, Object?>{
      'enabled': bounds != null,
      if (bounds != null) 'min': bounds.min.toJson(),
      if (bounds != null) 'max': bounds.max.toJson(),
    });
  }

  /// Activates an architectural section on the authoritative full scene.
  /// Android uses the same native ClipVolume implementation as Section Box.
  Future<void> _setSectionView(RenderSceneSection? section) async {
    _sectionView = section;
    if (section != null) _sectionBox = null;
    _notifyViewportListeners();
    await _invokeLatest('setSectionView', <String, Object?>{
      'enabled': section != null,
      if (section != null) 'start': section.start.toJson(),
      if (section != null) 'end': section.end.toJson(),
    });
  }

  Future<void> _setBackend(RenderSceneViewportBackend backend) async {
    if (_backend == backend) {
      return;
    }

    _backend = backend;
    if (backend == RenderSceneViewportBackend.native) {
      _nativeBridgeError = null;
      _nativeCacheNeedsReplay = _nativeCacheRequest != null;
    }
    _notifyViewportListeners();
    await _syncNativeBridge(includeScene: !_nativeSceneLoaded);
  }

  Future<void> _setInteractionMode(RenderSceneInteractionMode mode) async {
    if (_interactionMode == mode) {
      return;
    }

    _interactionMode = mode;
    if (mode.requiresPlanProjection &&
        _projectionMode != kDefaultPlanProjectionMode) {
      _projectionMode = kDefaultPlanProjectionMode;
    }

    _notifyViewportListeners();
    await _syncNativeBridge(
      includeScene: false,
      includeVisibleKinds: false,
    );
  }

}
