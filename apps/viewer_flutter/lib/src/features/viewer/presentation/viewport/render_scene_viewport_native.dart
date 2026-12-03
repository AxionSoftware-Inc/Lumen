part of 'render_scene_viewport_controller.dart';

extension _RenderSceneViewportNative on RenderSceneViewportController {
  /// Android Filament owns its live orbit camera, so its hit-test is the only
  /// picker that exactly matches what the user sees after native navigation.
  /// Keep the resulting selection in this controller so Flutter, Inspector
  /// and the renderer continue to share one selection authority.
  Future<Object?> _handleNativeCallback(MethodCall call) async {
    if (call.method == 'cameraChanged') {
      final payload = call.arguments;
      if (payload is Map<Object?, Object?>) {
        _adoptNativeCamera(payload);
      }
      return null;
    }
    if (call.method != 'objectTapped') {
      return null;
    }
    final payload = call.arguments as Map<Object?, Object?>?;
    final elementId = payload?['elementId']?.toString();
    await selectElement(elementId);
    await highlightElement(elementId);
    return null;
  }

  void _adoptNativeCamera(Map<Object?, Object?> payload) {
    if (_disposed) {
      return;
    }

    final centerPayload = payload['orbitCenter'];
    final center = centerPayload is Map<Object?, Object?>
        ? _nativePoint(centerPayload)
        : null;
    final yaw = _nativeNumber(payload['orbitYawRadians']);
    final pitch = _nativeNumber(payload['orbitPitchRadians']);
    final distance = _nativeNumber(payload['orbitDistance']);
    final zoomScale = _nativeNumber(payload['orbitZoomScale']);
    final topDownZoom = _nativeNumber(payload['topDownZoom']);
    if (center == null ||
        yaw == null ||
        pitch == null ||
        distance == null ||
        !distance.isFinite ||
        distance <= 0.0) {
      return;
    }

    if (_projectionMode.isPlanar) {
      final halfHeight = _projectionMode == RenderSceneProjectionMode.topDown
          ? (topDownZoom ?? math.max(distance * 0.6, 0.5))
          : math.max(distance * 0.6, 0.5);
      final viewportH = _viewportSize.height > 1.0 ? _viewportSize.height : 800.0;
      final nextPlanZoom = (viewportH / (2.0 * math.max(halfHeight, 0.25))).clamp(0.1, 2000.0);
      final changed = !_sameCameraPoint(_planCamera.center, center) ||
          !_sameCameraValue(_planCamera.zoom, nextPlanZoom) ||
          !_sameCameraPoint(_orbitCenter, center);
      if (!changed) return;
      _planCamera = RenderScenePlanCameraState(
        center: center,
        zoom: nextPlanZoom,
      );
      _orbitCenter = center;
      _orbitYawRadians = yaw;
      _orbitPitchRadians = pitch;
      _orbitDistance = distance;
      _cameraChanges.value++;
      _scheduleCameraNotification();
      return;
    }

    final nextPitch = pitch.clamp(
      -math.pi / 2.0 + 0.12,
      math.pi / 2.0 - 0.12,
    );
    final nextZoomScale =
        zoomScale != null && zoomScale.isFinite && zoomScale > 0.0
            ? zoomScale
            : _orbitZoomScale;
    final changed = !_sameCameraPoint(_orbitCenter, center) ||
        !_sameCameraValue(_orbitYawRadians, yaw) ||
        !_sameCameraValue(_orbitPitchRadians, nextPitch) ||
        !_sameCameraValue(_orbitDistance, distance) ||
        !_sameCameraValue(_orbitZoomScale, nextZoomScale);
    if (!changed) return;

    _orbitCenter = center;
    _orbitYawRadians = yaw;
    _orbitPitchRadians = nextPitch;
    _orbitDistance = distance;
    _orbitZoomScale = nextZoomScale;
    // Native Android already rendered the new frame. Invalidate only the
    // ViewCube instead of rebuilding the entire Flutter viewport for every
    // touch sample on a large model.
    _cameraChanges.value++;
  }

  RenderScenePoint? _nativePoint(Map<Object?, Object?> payload) {
    final x = _nativeNumber(payload['x']);
    final y = _nativeNumber(payload['y']);
    final z = _nativeNumber(payload['z']);
    if (x == null || y == null || z == null) return null;
    return RenderScenePoint(x: x, y: y, z: z);
  }

  double? _nativeNumber(Object? value) => value is num
      ? value.toDouble()
      : double.tryParse(value?.toString() ?? '');

  bool _sameCameraValue(double first, double second) =>
      (first - second).abs() < 1.0e-6;

  bool _sameCameraPoint(RenderScenePoint first, RenderScenePoint second) =>
      _sameCameraValue(first.x, second.x) &&
      _sameCameraValue(first.y, second.y) &&
      _sameCameraValue(first.z, second.z);

  Future<void> _syncNativeBridge({
    bool includeScene = true,
    bool includeVisibleKinds = true,
  }) {
    return _runNativeBridgeBatch<void>(() async {
      await _loadRememberedNativeBimCacheNow();
      await _syncNativeBridgeStateNow(
        includeScene: includeScene,
        includeVisibleKinds: includeVisibleKinds,
      );
    });
  }

  Future<void> _syncNativeBridgeStateNow({
    bool includeScene = true,
    bool includeVisibleKinds = true,
  }) async {
    if (_backend != RenderSceneViewportBackend.native || _channel == null) {
      return;
    }
    await _invokeNow('setProjectionMode', _projectionMode.name);
    await _invokeNow('setDisplayStyle', _displayStyle.name);
    await _invokeNow('setActiveDiscipline', _activeDiscipline.id);
    await _invokeNow('setViewportTheme', _viewportTheme.name);
    await _invokeNow('setOrbitProjectionStyle', _orbitProjectionStyle.name);
    await _invokeNow('setActiveLevelId', _activeLevelId);
    final currentScene = _scene;
    if (includeScene &&
        currentScene != null &&
        !_nativeGeometryActive &&
        !_nativeSceneRetained &&
        !_nativeSceneLoaded) {
      await _invokeNow(
        'loadRenderSceneJson',
        _nativeScenePayload(currentScene, preserveCamera: false),
      );
      _nativeSceneLoaded = _channel != null;
      _nativeSceneProjectionMode = _projectionMode;
    }

    if (includeVisibleKinds) {
      await _invokeNow('setVisibleKinds', _visibleKinds.toList());
    }
    final sectionBox = _sectionBox;
    await _invokeNow('setSectionBox', <String, Object?>{
      'enabled': sectionBox != null,
      if (sectionBox != null) 'min': sectionBox.min.toJson(),
      if (sectionBox != null) 'max': sectionBox.max.toJson(),
    });
    await _invokeNow('setCamera', _nativeCameraPayload());
    final sectionView = _sectionView;
    await _invokeNow('setSectionView', <String, Object?>{
      'enabled': sectionView != null,
      if (sectionView != null) 'start': sectionView.start.toJson(),
      if (sectionView != null) 'end': sectionView.end.toJson(),
    });
    await _invokeNow('setSelection', <String, Object?>{
      'ids': _selectedElementIds.toList(),
      'activeId': _activeElementId,
    });
    await _invokeNow('highlightElement', _highlightedElementId);
    final rectangle = _selectionRectangle;
    await _invokeNow('setSelectionRectangle', <String, Object?>{
      'left': rectangle?.left,
      'top': rectangle?.top,
      'right': rectangle?.right,
      'bottom': rectangle?.bottom,
      'crossing': _selectionRectangleCrossing,
    });
    final draftSurface = _draftSurface;
    if (draftSurface != null) {
      await _invokeNow('setDraftSurface',
          RenderSceneViewportController._surfaceDraftToPayload(draftSurface));
    }
    if (_nativeGeometryActive) {
      await _invokeNow('restoreNativeBimCachePresentation', null);
    } else if (_nativeSceneRetained) {
      await _invokeNow('restoreRetainedNativeScenePresentation', null);
    }
  }

  /// Keep the Android plan representation semantic and cheap. Family
  /// instances still keep their bounds and metadata for picking, but their
  /// 3D mesh is deliberately omitted while the native projection is 2D. The
  /// selection overlay draws the persisted family plan symbol instead. When
  /// switching to 3D this method returns the authoritative scene unchanged.
  /// Extracts the exact payload the native engine expects. Plan-only family
  /// instances still keep their bounds and metadata for picking, but their
  /// 3D mesh is deliberately omitted while the native projection is 2D. The
  /// selection overlay draws the persisted family plan symbol instead. When
  /// switching to 3D this method returns the authoritative scene unchanged.
  Map<String, Object?> _nativeScenePayload(
    RenderScene scene, {
    RenderSceneProjectionMode? projectionMode,
    bool? preserveCamera,
  }) {
    final effectiveProjectionMode = projectionMode ?? _projectionMode;
    // Allow BIM assets up to 50k objects to retain authoritative 3D meshes
    // for native Filament rendering without stripping them into empty proxy bounds.
    final useLargeSceneProxyGeometry =
        effectiveProjectionMode != RenderSceneProjectionMode.topDown &&
            scene.objects.length > 50000;
    if (useLargeSceneProxyGeometry) {
      // Do not serialize the authoritative meshes just to throw them away
      // below. Large 3D scenes use bounds-only native proxy geometry, so
      // construct that compact payload directly and keep the mesh peak out of
      // Dart, StandardMessageCodec and Kotlin.
      final objects = <Map<String, Object?>>[
        for (final object in scene.objects)
          <String, Object?>{
            if (object.elementId != null) 'element_id': object.elementId,
            'kind': object.kind,
            if (object.levelId != null) 'level_id': object.levelId,
            'selectable': object.selectable,
            'visible_by_default': object.visibleByDefault,
            'revision': object.revision,
            'bounds': object.bounds.toJson(),
            'mesh': RenderSceneMesh.empty().toJson(),
            'material_category': object.materialCategory,
            if (object.metadata.isNotEmpty) 'metadata': object.metadata,
          },
      ];
      return <String, Object?>{
        'scene_version': scene.sceneVersion,
        'units': scene.units,
        'coordinate_system': scene.coordinateSystem,
        'object_count': objects.length,
        'vertex_count': 0,
        'index_count': 0,
        'bounds': scene.bounds.toJson(),
        'levels': scene.levels.map((level) => level.toJson()).toList(),
        'materials': const <Object?>[],
        'wall_types': const <Object?>[],
        'floor_types': const <Object?>[],
        'roof_types': const <Object?>[],
        'sections': const <Object?>[],
        'objects': objects,
        'proxy_geometry': true,
        'projectionMode': effectiveProjectionMode.name,
        if (preserveCamera != null) 'preserveCamera': preserveCamera,
      };
    }

    final isTopDown = effectiveProjectionMode == RenderSceneProjectionMode.topDown;

    final objects = <Map<String, Object?>>[];
    var vertexCount = 0;
    var indexCount = 0;
    for (final object in scene.objects) {
      if (isTopDown && _isFamilyPlanObject(object)) {
        objects.add(encodeNativeRenderSceneObject(object, emptyMesh: true));
      } else {
        vertexCount += object.mesh.positions.length;
        indexCount += object.mesh.indices.length;
        objects.add(encodeNativeRenderSceneObject(object));
      }
    }
    return <String, Object?>{
      'scene_version': scene.sceneVersion,
      'units': scene.units,
      'coordinate_system': scene.coordinateSystem,
      'object_count': objects.length,
      'vertex_count': vertexCount,
      'index_count': indexCount,
      'bounds': scene.bounds.toJson(),
      'levels': scene.levels.map((level) => level.toJson()).toList(),
      'materials': const <Object?>[],
      'wall_types': const <Object?>[],
      'floor_types': const <Object?>[],
      'roof_types': const <Object?>[],
      'sections': const <Object?>[],
      'objects': objects,
      'projectionMode': effectiveProjectionMode.name,
      if (preserveCamera != null) 'preserveCamera': preserveCamera,
    };
  }

  bool _isFamilyPlanObject(RenderSceneObject object) {
    if (object.kindKey != 'column' && object.kindKey != 'proxy') {
      return false;
    }
    final assetId = object.metadata['family_asset_id'] ??
        object.metadata['property.family_asset_id'];
    return assetId != null && assetId.toString().trim().isNotEmpty;
  }

  Future<void> _loadRememberedNativeBimCache() async {
    await _runNativeBridgeBatch<void>(_loadRememberedNativeBimCacheNow);
  }

  Future<void> _loadRememberedNativeBimCacheNow() async {
    final request = _nativeCacheRequest;
    if (request == null ||
        !_nativeCacheNeedsReplay ||
        _channel == null ||
        _backend != RenderSceneViewportBackend.native ||
        _disposed) {
      return;
    }
    _nativeCacheNeedsReplay = false;
    _nativeGeometryActive = false;
    await _invokeNow('loadNativeBimCache', request);
    if (_backend == RenderSceneViewportBackend.native && _channel != null) {
      _nativeGeometryActive = true;
    }
  }
}

extension RenderSceneViewportNativeOperations on RenderSceneViewportController {
  Future<Map<Object?, Object?>?> nativeDiagnostics() async {
    final channel = _channel;
    if (channel == null) return null;
    try {
      return await channel.invokeMapMethod<Object?, Object?>('getDiagnostics');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Replaces the Android renderer's JSON mesh payload with a validated
  /// engine-owned IFC cache. Flutter keeps the semantic/2D scene authority;
  /// only the large 3D vertex and index buffers bypass Dart.
  Future<void> loadNativeBimCache({
    required String sourceIfcPath,
    required String cachePath,
  }) async {
    _nativeCacheRequest = <String, Object?>{
      'sourceIfcPath': sourceIfcPath,
      'cachePath': cachePath,
    };
    _nativeCacheNeedsReplay = true;
    _nativeGeometryActive = false;
    _nativeSceneRetained = false;
    _nativeSceneLoaded = false;
    _nativeSceneProjectionMode = null;
    await _loadRememberedNativeBimCache();
  }

  /// Validates/reopens a cache, or compiles it natively on a background
  /// Android thread. The returned scene contains element metadata and bounds
  /// only; all mesh buffers remain native DirectByteBuffers for Filament.
  Future<Map<Object?, Object?>?> prepareNativeBimCache({
    required String sourceIfcPath,
    required String cachePath,
  }) async {
    _nativeCacheRequest = <String, Object?>{
      'sourceIfcPath': sourceIfcPath,
      'cachePath': cachePath,
    };
    _nativeCacheNeedsReplay = true;
    _nativeGeometryActive = false;
    _nativeSceneRetained = false;
    _nativeSceneLoaded = false;
    _nativeSceneProjectionMode = null;
    return _runNativeBridgeBatch<Map<Object?, Object?>?>(() async {
      final channel = _channel;
      if (channel == null) return null;
      try {
        final result = await channel.invokeMapMethod<Object?, Object?>(
          'prepareNativeBimCache',
          <String, Object?>{
            'sourceIfcPath': sourceIfcPath,
            'cachePath': cachePath,
          },
        );
        if (result != null) {
          _nativeGeometryActive = true;
          _nativeCacheNeedsReplay = false;
        } else {
          _nativeCacheNeedsReplay = false;
        }
        return result;
      } on MissingPluginException {
        return null;
      } on PlatformException {
        return null;
      }
    });
  }

  /// Keeps the active floor available to the Android cache residency policy.
  /// Plans can then reuse the native cache without rebuilding the whole
  /// building when a neighboring tab is opened or closed.
  Future<void> setActiveLevelId(int? levelId) async {
    if (_activeLevelId == levelId) return;
    _activeLevelId = levelId;
    await _invokeLatest('setActiveLevelId', levelId);
  }

  /// Restores the cache-backed semantic overlay after a compatibility plan
  /// snapshot was used. No geometry or JSON mesh payload crosses the bridge.
  Future<void> restoreNativeBimCachePresentation() async {
    if (!_nativeGeometryActive) return;
    await _runNativeBridgeBatch<void>(() async {
      if (_nativeGeometryActive) {
        await _invokeNow('restoreNativeBimCachePresentation', null);
      }
    });
  }

  /// Restores the full-scene overlay after a retained JSON scene was used to
  /// display a nearby plan. No mesh payload crosses the bridge.
  Future<void> restoreRetainedNativeScenePresentation() async {
    if (!_nativeSceneRetained) return;
    await _runNativeBridgeBatch<void>(() async {
      if (_nativeSceneRetained) {
        await _invokeNow('restoreRetainedNativeScenePresentation', null);
      }
    });
  }
}

final Map<String, Object?> _emptyNativeMeshPayload = <String, Object?>{
  'flat_positions': Float32List(0),
  'indices': Int32List(0),
};

Map<String, Object?> encodeNativeRenderSceneObject(
  RenderSceneObject object, {
  bool emptyMesh = false,
}) {
  Float32List? flatFeatureEdges(List<RenderSceneFeatureEdge> edges) {
    if (edges.isEmpty) return null;
    final buffer = Float32List(edges.length * 7);
    var offset = 0;
    for (final edge in edges) {
      buffer[offset++] = edge.role == 'opening_contour' ? 1.0 : 0.0;
      buffer[offset++] = edge.start.x.toDouble();
      buffer[offset++] = edge.start.y.toDouble();
      buffer[offset++] = edge.start.z.toDouble();
      buffer[offset++] = edge.end.x.toDouble();
      buffer[offset++] = edge.end.y.toDouble();
      buffer[offset++] = edge.end.z.toDouble();
    }
    return buffer;
  }

  Map<String, Object?> meshPayload(RenderSceneMesh mesh) {
    if (!mesh.hasGeometry) {
      return _emptyNativeMeshPayload;
    }
    return <String, Object?>{
      'flat_positions': mesh.toFlatPositions(),
      'indices': mesh.toInt32Indices(),
      if (mesh.triangleMaterialIds.isNotEmpty)
        'triangle_material_ids': mesh.triangleMaterialIds,
    };
  }

  return <String, Object?>{
    if (object.elementId != null) 'element_id': object.elementId,
    'kind': object.kind,
    if (object.levelId != null) 'level_id': object.levelId,
    'selectable': object.selectable,
    'visible_by_default': object.visibleByDefault,
    'revision': object.revision,
    'bounds': object.bounds.toJson(),
    'mesh': emptyMesh ? _emptyNativeMeshPayload : meshPayload(object.mesh),
    'material_category': object.materialCategory,
    if (object.metadata.isNotEmpty) 'metadata': object.metadata,
    if (object.featureEdges.isNotEmpty)
      'flat_feature_edges': flatFeatureEdges(object.featureEdges),
  };
}

