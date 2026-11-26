part of 'render_scene_viewport_controller.dart';

extension _RenderSceneViewportGestures on RenderSceneViewportController {
  void _panPlanBy(Offset delta) {
    final descriptor = _projectionMode.planarDescriptor;
    if (descriptor == null) {
      return;
    }

    final zoom = math.max(_planCamera.zoom, 1e-6);
    _planCamera = _planCamera.copyWith(
      center: descriptor.planarPan(_planCamera.center, delta, zoom),
    );
    _cameraChanges.value++;
    if (defaultTargetPlatform == TargetPlatform.android &&
        _backend == RenderSceneViewportBackend.native &&
        _projectionMode != RenderSceneProjectionMode.topDown) {
      // In native Android 3D/elevation modes, native Filament owns live scene rendering.
      _scheduleNativeCameraSync();
    } else if (_projectionMode != RenderSceneProjectionMode.topDown) {
      _scheduleCameraNotification();
    }
  }

  void _zoomPlanBy(
    double scaleDelta, {
    Offset? focalPoint,
    Size? viewportSize,
  }) {
    if (!_projectionMode.isPlanar) {
      return;
    }

    final targetSize = viewportSize ?? _viewportSize;
    if (targetSize.width <= 1 || targetSize.height <= 1) {
      return;
    }

    final oldZoom = _planCamera.zoom;
    final effectiveScale = _settings.invertZoom && scaleDelta != 0.0
        ? (1.0 / scaleDelta)
        : scaleDelta;
    final nextZoom = (oldZoom * effectiveScale).clamp(0.1, 1500.0);
    if ((nextZoom - oldZoom).abs() < 1e-9) {
      return;
    }

    var nextCenter = _planCamera.center;
    if (focalPoint != null) {
      final viewportCenter =
          Offset(targetSize.width * 0.5, targetSize.height * 0.5);
      final before = _screenToModelWithCamera(
        localPosition: focalPoint,
        viewportCenter: viewportCenter,
        cameraState: _planCamera,
      );
      final zoomedCamera = _planCamera.copyWith(zoom: nextZoom);
      final after = _screenToModelWithCamera(
        localPosition: focalPoint,
        viewportCenter: viewportCenter,
        cameraState: zoomedCamera,
      );
      nextCenter = addPoint(
        zoomedCamera.center,
        subtractPoint(before, after),
      );
    }

    _planCamera = RenderScenePlanCameraState(
      center: nextCenter,
      zoom: nextZoom,
    );
    _cameraChanges.value++;
    if (defaultTargetPlatform == TargetPlatform.android &&
        _backend == RenderSceneViewportBackend.native &&
        _projectionMode != RenderSceneProjectionMode.topDown) {
      // In native Android 3D/elevation modes, native Filament owns live scene rendering.
      _scheduleNativeCameraSync();
    } else if (_projectionMode != RenderSceneProjectionMode.topDown) {
      _scheduleCameraNotification();
    }
  }

  void _panAndZoomPlanBy({
    required Offset focalDelta,
    required double scaleDelta,
    required Offset focalPoint,
    required Size viewportSize,
  }) {
    final descriptor = _projectionMode.planarDescriptor;
    if (descriptor == null) return;

    final targetSize = viewportSize.width > 1 && viewportSize.height > 1
        ? viewportSize
        : _viewportSize;

    var currentZoom = math.max(_planCamera.zoom, 1e-6);
    var currentCenter = _planCamera.center;

    // 1. Pan
    if (focalDelta.distanceSquared > 0.0) {
      currentCenter =
          descriptor.planarPan(currentCenter, focalDelta, currentZoom);
    }

    // 2. Zoom around focal point
    if (scaleDelta != 1.0 && targetSize.width > 1 && targetSize.height > 1) {
      final nextZoom = (currentZoom * scaleDelta).clamp(0.1, 1500.0);
      if ((nextZoom - currentZoom).abs() >= 1e-9) {
        final viewportCenter =
            Offset(targetSize.width * 0.5, targetSize.height * 0.5);
        final baseCamera = RenderScenePlanCameraState(
          center: currentCenter,
          zoom: currentZoom,
        );
        final before = _screenToModelWithCamera(
          localPosition: focalPoint,
          viewportCenter: viewportCenter,
          cameraState: baseCamera,
        );
        final zoomedCamera = RenderScenePlanCameraState(
          center: currentCenter,
          zoom: nextZoom,
        );
        final after = _screenToModelWithCamera(
          localPosition: focalPoint,
          viewportCenter: viewportCenter,
          cameraState: zoomedCamera,
        );
        currentCenter = addPoint(currentCenter, subtractPoint(before, after));
        currentZoom = nextZoom;
      }
    }

    _planCamera = RenderScenePlanCameraState(
      center: currentCenter,
      zoom: currentZoom,
    );
    _cameraChanges.value++;
    if (defaultTargetPlatform == TargetPlatform.android &&
        _backend == RenderSceneViewportBackend.native &&
        _projectionMode != RenderSceneProjectionMode.topDown) {
      // In native Android 3D/elevation modes, native Filament owns live scene rendering.
      _scheduleNativeCameraSync();
    } else if (_projectionMode != RenderSceneProjectionMode.topDown) {
      _scheduleCameraNotification();
    }
  }

  void _orbitBy(Offset delta, Size viewportSize) {
    if (!_projectionMode.is3D) {
      return;
    }

    final minDimension =
        math.max(math.min(viewportSize.width, viewportSize.height), 1.0);
    // Horizontal orbit follows the finger. Keep this sign aligned with the
    // native Android gesture path so tablet and fallback input feel identical.
    final sensitivity = _settings.orbitSensitivity.clamp(0.2, 5.0);
    _orbitYawRadians += (delta.dx / minDimension * math.pi * 1.25) * sensitivity;
    _orbitPitchRadians =
        (_orbitPitchRadians + (delta.dy / minDimension * math.pi * 0.95) * sensitivity)
            .clamp(-math.pi / 2.0 + 0.12, math.pi / 2.0 - 0.12);
    _cameraChanges.value++;
    _scheduleCameraNotification();
    _scheduleNativeCameraSync(forceOrbitCamera: true);
  }

  void _panOrbitBy(Offset delta, Size viewportSize) {
    if (!_projectionMode.is3D) {
      return;
    }

    final basis = _cameraBasis();
    final minDimension =
        math.max(math.min(viewportSize.width, viewportSize.height), 1.0);
    final worldScale = (_orbitDistance / math.max(_orbitZoomScale, 0.001)) /
        minDimension *
        0.95;
    final moveRight = scalePoint(basis.right, -delta.dx * worldScale);
    final moveUp = scalePoint(basis.up, delta.dy * worldScale);
    _orbitCenter = addPoint(_orbitCenter, addPoint(moveRight, moveUp));
    _cameraChanges.value++;
    _scheduleCameraNotification();
    _scheduleNativeCameraSync(forceOrbitCamera: true);
  }

  void _zoomOrbit(double scaleDelta) {
    if (!_projectionMode.is3D) {
      return;
    }

    // Close inspection is intentional. Keep only a tiny positive lower bound
    // so the camera scale never reaches zero; native camera code applies the
    // matching epsilon to the orbit distance.
    final effectiveDelta = _settings.invertZoom && scaleDelta != 0.0
        ? (1.0 / scaleDelta)
        : scaleDelta;
    _orbitZoomScale = math.max(_orbitZoomScale * effectiveDelta, 0.005);
    _cameraChanges.value++;
    _scheduleCameraNotification();
    _scheduleNativeCameraSync(forceOrbitCamera: true);
  }

  RenderScenePoint? _screenToModelPlan(Offset localPosition, Size viewportSize) {
    if (!_projectionMode.isPlanar) {
      return null;
    }

    final targetSize = viewportSize == Size.zero ? _viewportSize : viewportSize;
    if (targetSize.width <= 1 || targetSize.height <= 1) {
      return null;
    }

    final projection = RenderSceneProjection(
      sceneBounds: _sceneBounds,
      canvasSize: targetSize,
      projectionMode: _projectionMode,
      orbitProjectionStyle: _orbitProjectionStyle,
      planCamera: _planCamera,
      camera: camera,
      padding: RenderSceneViewportController._planPadding,
    );
    return projection.unprojectPlan(localPosition);
  }

}
