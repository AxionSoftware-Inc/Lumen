part of 'render_scene_viewport_controller.dart';

extension _RenderSceneViewportCamera on RenderSceneViewportController {
  void _resetCameraForBounds(RenderSceneBounds bounds) {
    final width = math.max(bounds.width, 0.001);
    final depth = math.max(bounds.depth, 0.001);
    final height = math.max(bounds.height, 0.001);
    final maxExtent = math.max(width, math.max(depth, height));

    _orbitCenter = RenderScenePoint(
      x: (bounds.min.x + bounds.max.x) * 0.5,
      y: (bounds.min.y + bounds.max.y) * 0.5,
      z: (bounds.min.z + bounds.max.z) * 0.5,
    );
    _orbitCenterBeforeSelection = null;
    _orbitYawRadians = math.pi / 4;
    _orbitPitchRadians = math.pi / 5.2;
    _orbitDistance = math.max(maxExtent * 2.4, 10.0);
    _orbitZoomScale = 1.0;
  }

  void _resetPlanForBounds(RenderSceneBounds bounds) {
    if (bounds.width <= 1e-6 && bounds.depth <= 1e-6) {
      // The zoom is derived from the actual post-layout viewport size.
      _planCamera = RenderScenePlanCameraState(
        center: const RenderScenePoint(x: 0, y: 0, z: 0),
        zoom: RenderSceneViewportController._emptyPlanZoomForViewport(
            _viewportSize),
      );
      return;
    }
    final center = RenderScenePoint(
      x: bounds.center.x,
      y: bounds.center.y,
      z: bounds.center.z,
    );
    _planCamera = RenderScenePlanCameraState(
      center: center,
      zoom: _zoomToFitBounds(bounds, _viewportSize),
    );
  }

  double _zoomToFitBounds(RenderSceneBounds bounds, Size viewportSize) {
    if (viewportSize.width <= RenderSceneViewportController._planPadding * 2 ||
        viewportSize.height <= RenderSceneViewportController._planPadding * 2) {
      return 1.0;
    }

    final usableWidth = math.max(
        viewportSize.width - RenderSceneViewportController._planPadding * 2,
        1.0);
    final usableHeight = math.max(
        viewportSize.height - RenderSceneViewportController._planPadding * 2,
        1.0);
    final descriptor = _projectionMode.planarDescriptor;
    final width = descriptor != null
        ? math.max(descriptor.boundsWidth(bounds), 1.0)
        : math.max(bounds.width, 1.0);
    final height = descriptor != null
        ? math.max(descriptor.boundsHeight(bounds), 1.0)
        : math.max(bounds.depth, 1.0);
    return math
        .min(usableWidth / width, usableHeight / height)
        .clamp(0.1, 480.0);
  }

  void _scheduleViewportRefit() {
    if (_viewportRefitScheduled) {
      return;
    }
    // The first layout of a newly opened project can schedule a refit while
    // the user is already drawing its first wall. Do not apply that stale
    // callback to a newer authoritative scene: it changes the plan zoom under
    // the finger and makes the next chained wall start at a different model
    // point than the one visible on screen.
    final scheduledSceneRevision = _sceneRevision;
    _viewportRefitScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _viewportRefitScheduled = false;
      if (_viewportSize == Size.zero ||
          _sceneRevision != scheduledSceneRevision) {
        return;
      }
      _resetPlanForBounds(_scene?.bounds ?? _sceneBounds);
      _notifyViewportListeners();
      _scheduleNativeCameraSync();
    });
  }

  void _scheduleNativeCameraSync({bool forceOrbitCamera = false}) {
    if (_nativeCameraSyncScheduled) {
      _nativeCameraSyncForceOrbitCamera =
          _nativeCameraSyncForceOrbitCamera || forceOrbitCamera;
      return;
    }
    _nativeCameraSyncForceOrbitCamera =
        _nativeCameraSyncForceOrbitCamera || forceOrbitCamera;
    _nativeCameraSyncScheduled = true;
    // Pointer events can arrive several times before Flutter presents the
    // next frame. Send only the newest camera state once per frame; otherwise
    // MethodChannel calls queue up and make planar tablet navigation visibly
    // lag behind the finger.
    // [FIX: 2D Plan View 2-finger pan & zoom]
    // In 2D views on Android tablets, Flutter widgets do not repaint on camera
    // gestures because rendering is handled exclusively by native Filament.
    // Explicitly scheduling a frame guarantees that addPostFrameCallback executes
    // and flushes updated camera coordinates (setCamera) to Filament immediately.
    SchedulerBinding.instance.scheduleFrame();
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _nativeCameraSyncScheduled = false;
      _nativeCameraSyncPending = true;
      if (_nativeCameraSyncSending || _disposed) return;
      _nativeCameraSyncSending = true;
      unawaited(_flushNativeCameraSync());
    });
  }

  Future<void> _flushNativeCameraSync() async {
    while (_nativeCameraSyncPending && !_disposed) {
      _nativeCameraSyncPending = false;
      final forceOrbitCamera = _nativeCameraSyncForceOrbitCamera;
      _nativeCameraSyncForceOrbitCamera = false;
      // Read the payload only after the command reaches the FIFO lane. If a
      // scene rebuild is ahead of it, the camera command then represents the
      // latest camera rather than another stale pointer sample.
      await _runNativeBridgeBatch<void>(
        () => _invokeNow(
          'setCamera',
          _nativeCameraPayload(forceOrbitCamera: forceOrbitCamera),
        ),
      );
    }
    _nativeCameraSyncSending = false;
  }

  Map<String, Object?> _nativeCameraPayload({
    bool forceOrbitCamera = false,
  }) {
    final orbitCenter = _orbitCenter;
    final planCenter = _planCamera.center;
    return <String, Object?>{
      if (forceOrbitCamera) 'forceOrbitCamera': true,
      'orbitCenter': <String, double>{
        'x': orbitCenter.x,
        'y': orbitCenter.y,
        'z': orbitCenter.z,
      },
      'orbitYawRadians': _orbitYawRadians,
      'orbitPitchRadians': _orbitPitchRadians,
      'orbitDistance': _orbitDistance,
      'orbitZoomScale': _orbitZoomScale,
      'planCenter': <String, double>{
        'x': planCenter.x,
        'y': planCenter.y,
        'z': planCenter.z,
      },
      'planZoom': _planCamera.zoom,
      // `planZoom` is expressed in Flutter logical pixels per metre.  The
      // Android PlatformView is measured in physical pixels, so it must not
      // infer a world-space orthographic size from a fixed pixel constant.
      'planViewportHeight': _viewportSize.height,
    };
  }

  Future<T> _runNativeBridgeBatch<T>(Future<T> Function() operation) {
    return _nativeBridgeQueue.run<T>(operation);
  }

  /// Queues only the newest value for a renderer state command. The serial
  /// lane still preserves ordering with scene transactions, but old selection,
  /// filter and style updates become no-ops when they finally reach the lane.
  /// This prevents a long authoring session from filling the MethodChannel
  /// with states that the user has already replaced.
  Future<void> _invokeLatest(String method, [Object? arguments]) {
    final revision = (_nativeCoalescedCommandRevisions[method] ?? 0) + 1;
    _nativeCoalescedCommandRevisions[method] = revision;
    return _runNativeBridgeBatch<void>(() async {
      if (_nativeCoalescedCommandRevisions[method] != revision) return;
      await _invokeNow(method, arguments);
    });
  }

  Future<void> _invoke(String method, [Object? arguments]) {
    return _runNativeBridgeBatch<void>(
      () => _invokeNow(method, arguments),
    );
  }

  Future<void> _invokeNow(String method, [Object? arguments]) async {
    final channel = _channel;
    if (channel == null || _backend != RenderSceneViewportBackend.native) {
      return;
    }

    try {
      await channel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      _switchToFallback('Native viewport method "$method" is unavailable.');
    } on PlatformException {
      _switchToFallback('Native viewport method "$method" failed.');
    }
  }

  RenderScenePoint _screenToModelWithCamera({
    required Offset localPosition,
    required Offset viewportCenter,
    required RenderScenePlanCameraState cameraState,
  }) {
    final descriptor = _projectionMode.planarDescriptor;
    if (descriptor == null) {
      return cameraState.center;
    }
    return descriptor.screenToModel(
      localPosition: localPosition,
      viewportCenter: viewportCenter,
      cameraState: cameraState,
    );
  }

  RenderSceneCameraBasis _cameraBasis() {
    return buildCameraBasis(
      center: _orbitCenter,
      yawRadians: _orbitYawRadians,
      pitchRadians: _orbitPitchRadians,
      distance: _orbitDistance,
    );
  }
}
