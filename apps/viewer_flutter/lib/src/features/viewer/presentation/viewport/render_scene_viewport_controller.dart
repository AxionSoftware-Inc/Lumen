import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../../../core/application/concurrency/async_serial_queue.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import 'render_scene_viewport_planar.dart';
import 'render_scene_viewport_projection.dart';
import 'render_scene_viewport_types.dart';
import '../../../../plugins/object_pattern_style/object_pattern_style_plugin.dart';
import '../../../../app/settings/app_settings_model.dart';

part 'render_scene_viewport_camera.dart';
part 'render_scene_viewport_native.dart';

class RenderSceneViewportController extends RenderSceneViewportActions {
  RenderSceneViewportController({
    Set<String>? visibleKinds,
    RenderSceneViewportBackend? backend,
  })  : _visibleKinds = visibleKinds ?? kDefaultVisibleSceneKinds.toSet(),
        // Flutter remains the owner of all interaction overlays. On Android
        // the geometry layer can therefore start in Filament immediately,
        // while macOS/tests keep the canvas fallback.
        _backend = backend ??
            (defaultTargetPlatform == TargetPlatform.android
                ? RenderSceneViewportBackend.native
                : RenderSceneViewportBackend.fallback);

  static const double _planPadding = 48;
  // Blank projects have no geometry yet. Do not treat their zero-sized bounds
  // as a one-metre object: that makes the first wall fill the tablet and
  // leaves no comfortable working area for subsequent segments.
  static const double _emptyPlanMeters = 30.0;

  RenderScene? _scene;
  Set<String> _visibleKinds;
  Set<String> _selectedElementIds = <String>{};
  String? _activeElementId;
  int? _selectedLevelId;
  int? _activeLevelId;
  String? _highlightedElementId;
  ObjectStyleRegistry? _styleRegistry;

  ObjectStyleRegistry? get styleRegistry => _styleRegistry;
  set styleRegistry(ObjectStyleRegistry? value) {
    if (_styleRegistry == value) return;
    _styleRegistry?.removeListener(_onStyleRegistryChanged);
    _styleRegistry = value;
    _styleRegistry?.addListener(_onStyleRegistryChanged);
    notifyListeners();
  }

  void _onStyleRegistryChanged() {
    if (!_disposed) notifyListeners();
  }

  int _fitRevision = 0;
  int _sceneRevision = 0;
  // A scene commit can arrive faster than Android can rebuild Filament
  // renderables. Older JSON snapshots are no longer useful once a newer
  // snapshot exists; keep their queued bridge transactions cancellable at the
  // queue boundary so they cannot repaint an old model over the new one.
  int _nativeSceneTransactionRevision = 0;
  final Map<String, int> _nativeCoalescedCommandRevisions = <String, int>{};
  bool _nativeCameraSyncScheduled = false;
  bool _nativeCameraSyncPending = false;
  bool _nativeCameraSyncSending = false;
  bool _nativeCameraSyncForceOrbitCamera = false;
  bool _cameraNotificationScheduled = false;
  final ValueNotifier<int> _cameraChanges = ValueNotifier<int>(0);
  bool _draftNotificationScheduled = false;
  late final _FrameCoalescedBridgeSender<RenderSceneObjectMoveDraft?>
      _objectMoveBridge =
      _FrameCoalescedBridgeSender<RenderSceneObjectMoveDraft?>(
    (pending) => _invoke('setObjectMovePreview', <String, Object?>{
      'elementId': pending?.object.elementId,
      'deltaX': pending?.delta.x ?? 0.0,
      'deltaY': pending?.delta.y ?? 0.0,
    }),
  );
  late final _FrameCoalescedBridgeSender<Map<String, Object?>?>
      _selectionRectangleBridge =
      _FrameCoalescedBridgeSender<Map<String, Object?>?>(
    (payload) => _invoke('setSelectionRectangle', payload),
  );
  bool _disposed = false;
  // When true, Filament owns all large geometry through a validated
  // `.bimcache`; Flutter retains only the compact semantic envelope.
  bool _nativeGeometryActive = false;
  // A normal JSON scene can also stay resident while a nearby-level plan is
  // presented. This is separate from the IFC cache flag because the scene is
  // still owned by the ordinary Filament batches.
  bool _nativeSceneRetained = false;
  bool _nativeSceneLoaded = false;
  RenderSceneProjectionMode? _nativeSceneProjectionMode;
  // Keep the last cache request so a PlatformView recreation can restore the
  // native geometry without asking Dart to resend a large JSON mesh payload.
  Map<String, Object?>? _nativeCacheRequest;
  bool _nativeCacheNeedsReplay = false;

  RenderSceneProjectionMode _projectionMode = kDefaultPlanProjectionMode;
  RenderSceneOrbitProjectionStyle _orbitProjectionStyle =
      RenderSceneOrbitProjectionStyle.perspective;
  RenderSceneDisplayStyle _displayStyle = RenderSceneDisplayStyle.solid;
  RenderSceneViewportTheme _viewportTheme = RenderSceneViewportTheme.light;
  RenderSceneViewportBackend _backend;
  RenderSceneInteractionMode _interactionMode =
      RenderSceneInteractionMode.select;

  RenderSceneBounds _sceneBounds = RenderSceneBounds.zero();
  RenderSceneBounds? _sectionBox;
  RenderSceneSection? _sectionView;
  Size _viewportSize = Size.zero;
  bool _viewportRefitScheduled = false;

  RenderScenePoint _orbitCenter = RenderScenePoint.zero();
  // A temporary selection pivot must not overwrite the user's previous orbit
  // target. Restore this center when the selection is cleared.
  RenderScenePoint? _orbitCenterBeforeSelection;
  double _orbitYawRadians = math.pi / 4;
  double _orbitPitchRadians = math.pi / 5;
  double _orbitDistance = 24.0;
  double _orbitZoomScale = 1.0;
  RenderSceneCameraState? _cachedCameraState;

  RenderScenePlanCameraState _planCamera = const RenderScenePlanCameraState(
    center: RenderScenePoint(x: 0, y: 0, z: 0),
    zoom: 1.0,
  );

  RenderScenePoint? _draftWallStart;

  ViewerAppSettings _settings = const ViewerAppSettings.defaults();
  ViewerAppSettings get settings => _settings;

  bool _shadowsEnabled = false;

  bool get shadowsEnabled => _shadowsEnabled;

  /// Toggles Revit-style directional sun shadows in the 3D viewport.
  ///
  /// Synchronizes with the native Android Filament renderer via MethodChannel
  /// (`setRenderPerformanceSettings`), toggling `View.setShadowingEnabled`
  /// and sun shadow map generation without rebuilding scene geometry.
  Future<void> setShadowsEnabled(bool enabled) async {
    if (_shadowsEnabled == enabled) return;
    _shadowsEnabled = enabled;
    _scheduleNativePerformanceSync();
    notifyListeners();
  }

  void applySettings(ViewerAppSettings settings) {
    if (_settings == settings) return;
    _settings = settings;
    _shadowsEnabled = settings.dynamicShadows;
    _cachedCameraState = null;
    _scheduleNativePerformanceSync();
    notifyListeners();
  }

  void _scheduleNativePerformanceSync() {
    final channel = _channel;
    if (channel == null) return;
    unawaited(
      channel.invokeMethod<void>(
        'setRenderPerformanceSettings',
        <String, Object?>{
          'dynamicShadows': _shadowsEnabled,
          'ambientOcclusion': _settings.ambientOcclusion,
          'antiAliasing': _settings.antiAliasing,
          'targetFps': _settings.targetFps,
        },
      ).catchError((_) {}),
    );
  }
  RenderScenePoint? _draftWallEnd;
  RenderSceneWallArcDraft? _draftWallArc;
  RenderSceneOpeningDraft? _draftOpening;
  RenderSceneSurfaceDraft? _draftSurface;
  RenderSceneObjectMoveDraft? _draftObjectMove;
  Rect? _selectionRectangle;
  bool _selectionRectangleCrossing = false;

  MethodChannel? _channel;
  // Every native command, including camera/selection updates, must share one
  // FIFO lane. MethodChannel calls can otherwise overlap while the Android
  // renderer is rebuilding a scene, leaving old transforms or selection
  // overlays visible over a newer model state.
  final AsyncSerialQueue _nativeBridgeQueue = AsyncSerialQueue();
  Completer<void>? _nativeBridgeReady;
  String? _nativeBridgeError;

  @override
  RenderScene? get scene => _scene;

  @override
  Set<String> get visibleKinds => _visibleKinds;

  @override
  Set<String> get selectedElementIds =>
      Set<String>.unmodifiable(_selectedElementIds);

  @override
  String? get activeElementId => _activeElementId;

  @override
  int? get selectedLevelId => _selectedLevelId;

  /// Compatibility alias. New code should use [activeElementId].
  @override
  String? get selectedElementId => _activeElementId;

  @override
  String? get highlightedElementId => _highlightedElementId;

  @override
  int get fitRevision => _fitRevision;

  @override
  int get sceneRevision => _sceneRevision;

  @override
  RenderSceneProjectionMode get projectionMode => _projectionMode;

  @override
  RenderSceneOrbitProjectionStyle get orbitProjectionStyle =>
      _orbitProjectionStyle;

  @override
  RenderSceneDisplayStyle get displayStyle => _displayStyle;

  @override
  RenderSceneViewportTheme get viewportTheme => _viewportTheme;

  @override
  RenderSceneViewportBackend get backend => _backend;

  @override
  RenderSceneInteractionMode get interactionMode => _interactionMode;

  @override
  RenderScenePlanCameraState get planCamera => _planCamera;

  @override
  RenderSceneCameraState get camera {
    final cached = _cachedCameraState;
    if (cached != null &&
        cached.center == _orbitCenter &&
        cached.distance == _orbitDistance &&
        cached.yawRadians == _orbitYawRadians &&
        cached.pitchRadians == _orbitPitchRadians &&
        cached.zoomScale == _orbitZoomScale &&
        cached.fovDegrees == _settings.cameraFov) {
      return cached;
    }
    return _cachedCameraState = RenderSceneCameraState(
      center: _orbitCenter,
      distance: _orbitDistance,
      yawRadians: _orbitYawRadians,
      pitchRadians: _orbitPitchRadians,
      zoomScale: _orbitZoomScale,
      fovDegrees: _settings.cameraFov,
    );
  }

  /// Lightweight camera-only invalidation for overlays that must follow the
  /// native Filament camera without rebuilding the entire viewport tree.
  ValueListenable<int> get cameraChanges => _cameraChanges;

  @override
  RenderScenePoint? get draftWallStart => _draftWallStart;

  @override
  RenderScenePoint? get draftWallEnd => _draftWallEnd;

  @override
  RenderSceneWallArcDraft? get draftWallArc => _draftWallArc;

  @override
  RenderSceneOpeningDraft? get draftOpening => _draftOpening;

  @override
  RenderSceneSurfaceDraft? get draftSurface => _draftSurface;

  @override
  RenderSceneObjectMoveDraft? get draftObjectMove => _draftObjectMove;

  Rect? get selectionRectangle => _selectionRectangle;
  bool get selectionRectangleCrossing => _selectionRectangleCrossing;

  bool get hasNativeBridge => _channel != null;

  /// Non-null only after the Android bridge failed and the controller moved
  /// to the Flutter renderer. The workspace can surface this diagnostic while
  /// still keeping the model interactive.
  String? get nativeBridgeError => _nativeBridgeError;

  void _switchToFallback(String message) {
    if (_backend != RenderSceneViewportBackend.native ||
        defaultTargetPlatform != TargetPlatform.android ||
        _disposed) {
      return;
    }
    _nativeGeometryActive = false;
    _nativeSceneRetained = false;
    _nativeSceneLoaded = false;
    _nativeSceneProjectionMode = null;
    _nativeBridgeError = message;
    _backend = RenderSceneViewportBackend.fallback;
    notifyListeners();
  }

  /// True while the live Android viewport owns the IFC mesh through the
  /// engine-backed `.bimcache`. Navigation must not replace that geometry
  /// with the legacy JSON scene just to change projection or scope.
  bool get hasNativeGeometry => _nativeGeometryActive;

  /// True when the native renderer still owns a previously loaded full scene
  /// while Flutter is showing a lightweight compatibility/plan snapshot.
  bool get hasRetainedNativeScene => _nativeSceneRetained;

  /// True when the last ordinary native load was a full 3D scene that can be
  /// kept resident while a plan compatibility snapshot is presented.
  bool get hasRetainableNativeScene =>
      _nativeSceneRetained ||
      (_backend == RenderSceneViewportBackend.native && _nativeSceneLoaded);

  /// Waits for the PlatformView channel created after a lightweight loading
  /// scene has mounted.  IFC import starts from the start screen, where the
  /// native view does not exist yet; this lets the native-first cache path
  /// begin without ever serializing a full mesh scene to Dart first.
  Future<bool> waitForNativeBridge({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (_channel != null) return true;
    final ready = _nativeBridgeReady ??= Completer<void>();
    try {
      await ready.future.timeout(timeout);
    } on TimeoutException {
      _switchToFallback('Native viewport bridge timed out.');
      return false;
    }
    return _channel != null;
  }

  RenderSceneBounds get sceneBounds => _scene?.bounds ?? _sceneBounds;
  RenderSceneBounds? get sectionBox => _sectionBox;
  bool get hasSectionBox => _sectionBox != null;
  bool get hasSectionView => _sectionView != null;

  /// Flutter owns planar section/elevation gestures so the model, levels and
  /// hit testing all use the same [RenderScenePlanarDescriptor]. Native keeps
  /// interaction for the 3D Section Box, whose handles live in Filament.
  bool get nativeOwnsClipGestures =>
      _sectionBox != null && _projectionMode.is3D;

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

  Future<void> attachNativeBridge(int viewId) async {
    _channel = MethodChannel('tbe/render_scene_view_$viewId');
    _channel!.setMethodCallHandler(_handleNativeCallback);
    final ready = _nativeBridgeReady;
    if (ready != null && !ready.isCompleted) ready.complete();
    await _syncNativeBridge(includeScene: !_nativeSceneLoaded);
    _scheduleNativePerformanceSync();

    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 250)).then((_) {
        if (_disposed || _channel == null) return Future<void>.value();
        return _syncNativeBridge(
          includeScene: !_nativeSceneLoaded,
          includeVisibleKinds: false,
        );
      }),
    );
  }

  void detachNativeBridge() {
    _nativeSceneTransactionRevision += 1;
    _nativeCoalescedCommandRevisions.clear();
    _channel?.setMethodCallHandler(null);
    _channel = null;
    // The Android PlatformView may be recreated while the Flutter controller
    // survives (for example after a route/lifecycle transition). Its native
    // scene is gone with the old view, so replay the remembered cache request
    // when the new channel attaches.
    _nativeGeometryActive = false;
    _nativeSceneRetained = false;
    _nativeSceneLoaded = false;
    _nativeSceneProjectionMode = null;
    _nativeCacheNeedsReplay = _nativeCacheRequest != null;
    _nativeBridgeReady = null;
  }

  @override
  Future<void> loadRenderScene(
    RenderScene scene, {
    Set<String>? visibleKinds,
    RenderSceneProjectionMode? payloadProjectionMode,
  }) async {
    await updateRenderScene(
      scene,
      resetView: true,
      visibleKinds: visibleKinds,
      payloadProjectionMode: payloadProjectionMode,
    );
  }

  Future<void> updateRenderScene(
    RenderScene scene, {
    bool resetView = false,
    bool preserveNativeGeometry = false,
    bool syncCompatibilitySceneWithNativeGeometry = false,
    Set<String>? visibleKinds,
    RenderSceneProjectionMode? payloadProjectionMode,
  }) async {
    final contractIssues = RenderSceneCoordinateContract.issuesForScene(scene);
    if (contractIssues.isNotEmpty) {
      throw ArgumentError.value(
        scene,
        'scene',
        'RenderScene contract rejected: ${contractIssues.join(' ')}',
      );
    }
    if (!preserveNativeGeometry) {
      _nativeGeometryActive = false;
      _nativeSceneRetained = false;
      _nativeSceneLoaded = false;
      _nativeSceneProjectionMode = null;
      _nativeCacheRequest = null;
      _nativeCacheNeedsReplay = false;
    }
    if (visibleKinds != null) {
      _visibleKinds = visibleKinds.toSet();
    }
    if (payloadProjectionMode != null) {
      _projectionMode = payloadProjectionMode;
    }
    _scene = scene;
    _sceneBounds = scene.bounds;
    _sceneRevision += 1;
    final nativeSceneTransactionRevision = ++_nativeSceneTransactionRevision;
    _fitRevision += 1;

    if (resetView) {
      _resetCameraForBounds(scene.bounds);
      _resetPlanForBounds(scene.bounds);
      _sectionBox = null;
      _sectionView = null;
    }

    notifyListeners();

    // Apply the category policy and scene in one native transaction. Without
    // this boundary, a visibility/camera/selection command from another
    // gesture could land between the scene load and its state synchronization,
    // producing a mixed frame where some elements move and others appear
    // frozen.
    await _runNativeBridgeBatch<void>(() async {
      if (_backend != RenderSceneViewportBackend.native ||
          _channel == null ||
          nativeSceneTransactionRevision != _nativeSceneTransactionRevision) {
        return;
      }
      await _loadRememberedNativeBimCacheNow();
      // Cache preparation can yield back to the Dart event loop. A newer
      // authoring commit may have superseded this transaction while the
      // native cache was opening, so check again before sending a large mesh
      // payload to Android.
      if (_channel == null ||
          nativeSceneTransactionRevision != _nativeSceneTransactionRevision) {
        return;
      }
      if (visibleKinds != null) {
        await _invokeNow('setVisibleKinds', _visibleKinds.toList());
      }
      if (!_nativeGeometryActive || syncCompatibilitySceneWithNativeGeometry) {
        await _invokeNow(
          syncCompatibilitySceneWithNativeGeometry
              ? 'loadRenderSceneJsonPreserveNativeCache'
              : 'loadRenderSceneJson',
          _nativeScenePayload(
            scene,
            projectionMode: payloadProjectionMode,
            preserveCamera: !resetView,
          ),
        );
        _nativeSceneLoaded = _channel != null;
        if (!syncCompatibilitySceneWithNativeGeometry) {
          _nativeSceneProjectionMode = payloadProjectionMode ?? _projectionMode;
        } else {
          _nativeSceneRetained = _nativeSceneLoaded;
        }
      }
      // The authoritative scene was just sent above. The remaining bridge
      // synchronization is state-only; sending the same JSON again here made
      // every authoring commit enter the native scene loader twice.
      await _syncNativeBridgeStateNow(
        includeScene: false,
        includeVisibleKinds: visibleKinds == null,
      );
    });
  }

  Future<void> loadNativeSceneSummary(
    RenderScene scene, {
    Set<String>? visibleKinds,
  }) =>
      updateRenderScene(
        scene,
        resetView: true,
        preserveNativeGeometry: true,
        visibleKinds: visibleKinds,
      );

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

  @override
  Future<void> clearScene() async {
    _nativeSceneTransactionRevision += 1;
    _nativeCoalescedCommandRevisions.clear();
    _nativeGeometryActive = false;
    _nativeSceneRetained = false;
    _nativeSceneLoaded = false;
    _nativeSceneProjectionMode = null;
    _nativeCacheRequest = null;
    _nativeCacheNeedsReplay = false;
    _scene = null;
    _selectedElementIds = <String>{};
    _activeElementId = null;
    _selectedLevelId = null;
    _highlightedElementId = null;
    _sceneBounds = RenderSceneBounds.zero();
    _sectionBox = null;
    _sectionView = null;
    _sceneRevision += 1;
    _fitRevision += 1;
    _planCamera = const RenderScenePlanCameraState(
      center: RenderScenePoint(x: 0, y: 0, z: 0),
      zoom: 1.0,
    );
    _orbitCenter = RenderScenePoint.zero();
    _orbitCenterBeforeSelection = null;
    _orbitDistance = 24.0;
    _orbitZoomScale = 1.0;
    _draftWallStart = null;
    _draftWallEnd = null;
    _draftOpening = null;
    _draftSurface = null;
    _draftObjectMove = null;
    _objectMoveBridge.reset();
    _selectionRectangle = null;
    _selectionRectangleCrossing = false;
    _selectionRectangleBridge.reset();

    notifyListeners();

    await _invoke('clearScene');
  }

  @override
  Future<void> fitCamera() async {
    final bounds = _scene?.bounds ?? _sceneBounds;
    _resetCameraForBounds(bounds);
    _resetPlanForBounds(bounds);
    _fitRevision += 1;

    notifyListeners();

    await _invoke('fitCamera');
    // Native fit uses renderable bounds and is only a surface-level fallback.
    // Re-apply Flutter's plan camera after it so a floor plan cannot open with
    // the native 3D framing and require a gesture to recover.
    if (_projectionMode != RenderSceneProjectionMode.isometric) {
      _scheduleNativeCameraSync();
    }
  }

  @override
  Future<void> restoreCameraState(RenderSceneCameraState state) async {
    if (_projectionMode != RenderSceneProjectionMode.isometric) {
      _projectionMode = RenderSceneProjectionMode.isometric;
    }
    _orbitCenter = state.center;
    _orbitYawRadians = state.yawRadians;
    _orbitPitchRadians = state.pitchRadians.clamp(
      -math.pi / 2.0 + 0.12,
      math.pi / 2.0 - 0.12,
    );
    _orbitDistance = state.distance;
    _orbitZoomScale = state.zoomScale;
    _cachedCameraState = null;
    notifyListeners();
    await _runNativeBridgeBatch<void>(
      () => _invokeNow(
        'setCamera',
        _nativeCameraPayload(forceOrbitCamera: true),
      ),
    );
  }

  @override
  Future<RenderSceneCameraState> getLiveCamera() async {
    try {
      final res = await _channel?.invokeMethod<Map<Object?, Object?>>('getCamera');
      if (res != null) {
        _adoptNativeCamera(res);
      }
    } catch (_) {}
    return camera;
  }

  static double _emptyPlanZoomForViewport(Size viewportSize) {
    if (viewportSize.height <= _planPadding * 2) {
      // The first scene update can happen before PlatformView layout. The
      // post-layout refit replaces this provisional value with the exact
      // 30-metre viewport scale.
      return 40.0;
    }
    final usableHeight = math.max(viewportSize.height - _planPadding * 2, 1.0);
    return usableHeight / _emptyPlanMeters;
  }

  @override
  Future<void> setVisibleKinds(Set<String> kinds) async {
    _visibleKinds = kinds;
    notifyListeners();
    await _invokeLatest('setVisibleKinds', kinds.toList());
  }

  @override
  Future<void> setProjectionMode(RenderSceneProjectionMode mode) async {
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

    notifyListeners();
    await _syncNativeBridge(
      includeScene: false,
      includeVisibleKinds: false,
    );
  }

  @override
  Future<void> setOrbitOrientation({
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
    notifyListeners();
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
  void previewOrbitOrientation({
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
      notifyListeners();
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
  Future<void> resyncViewport() async {
    if (_disposed) return;
    _cameraChanges.value++;
    _scheduleCameraNotification();
    _scheduleNativeCameraSync(forceOrbitCamera: true);
    if (_backend == RenderSceneViewportBackend.native && _channel != null) {
      await _invokeNow('requestRender');
    }
  }

  @override
  Future<void> setOrbitProjectionStyle(
    RenderSceneOrbitProjectionStyle style,
  ) async {
    if (_orbitProjectionStyle == style) {
      return;
    }

    _orbitProjectionStyle = style;
    notifyListeners();
    await _syncNativeBridge(
      includeScene: false,
      includeVisibleKinds: false,
    );
  }

  @override
  Future<void> setDisplayStyle(RenderSceneDisplayStyle style) async {
    if (_displayStyle == style) {
      return;
    }

    _displayStyle = style;
    notifyListeners();
    await _invokeLatest('setDisplayStyle', style.name);
  }

  @override
  Future<void> setViewportTheme(RenderSceneViewportTheme theme) async {
    if (_viewportTheme == theme) return;
    _viewportTheme = theme;
    notifyListeners();
    await _invokeLatest('setViewportTheme', theme.name);
  }

  /// Native ClipVolume for the live 3D viewport. It clips render triangles
  /// only; the document and quantity model remain whole and authoritative.
  Future<void> setSectionBox(RenderSceneBounds? bounds) async {
    _sectionBox = bounds;
    if (bounds != null) _sectionView = null;
    notifyListeners();
    await _invokeLatest('setSectionBox', <String, Object?>{
      'enabled': bounds != null,
      if (bounds != null) 'min': bounds.min.toJson(),
      if (bounds != null) 'max': bounds.max.toJson(),
    });
  }

  /// Activates an architectural section on the authoritative full scene.
  /// Android uses the same native ClipVolume implementation as Section Box.
  Future<void> setSectionView(RenderSceneSection? section) async {
    _sectionView = section;
    if (section != null) _sectionBox = null;
    notifyListeners();
    await _invokeLatest('setSectionView', <String, Object?>{
      'enabled': section != null,
      if (section != null) 'start': section.start.toJson(),
      if (section != null) 'end': section.end.toJson(),
    });
  }

  @override
  Future<void> setBackend(RenderSceneViewportBackend backend) async {
    if (_backend == backend) {
      return;
    }

    _backend = backend;
    if (backend == RenderSceneViewportBackend.native) {
      _nativeBridgeError = null;
      _nativeCacheNeedsReplay = _nativeCacheRequest != null;
    }
    notifyListeners();
    await _syncNativeBridge(includeScene: !_nativeSceneLoaded);
  }

  @override
  Future<void> setInteractionMode(RenderSceneInteractionMode mode) async {
    if (_interactionMode == mode) {
      return;
    }

    _interactionMode = mode;
    if (mode.requiresPlanProjection &&
        _projectionMode != kDefaultPlanProjectionMode) {
      _projectionMode = kDefaultPlanProjectionMode;
    }

    notifyListeners();
    await _syncNativeBridge(
      includeScene: false,
      includeVisibleKinds: false,
    );
  }

  @override
  void setWallDraft(RenderScenePoint? start, RenderScenePoint? end) {
    _draftWallStart = start;
    _draftWallEnd = end;
    _draftWallArc = null;
    _scheduleDraftNotification();
  }

  @override
  void setWallArcDraft(RenderSceneWallArcDraft? draft) {
    _draftWallArc = draft;
    if (draft != null) {
      _draftWallStart = null;
      _draftWallEnd = null;
    }
    _scheduleDraftNotification();
  }

  @override
  void setOpeningDraft(RenderSceneOpeningDraft? draft) {
    _draftOpening = draft;
    _scheduleDraftNotification();
  }

  @override
  void setSurfaceDraft(RenderSceneSurfaceDraft? draft) {
    _draftSurface = draft;
    _scheduleDraftNotification();
  }

  @override
  void setObjectMoveDraft(RenderSceneObjectMoveDraft? draft) {
    if (_draftObjectMove == draft) return;
    _draftObjectMove = draft;
    _scheduleDraftNotification();
    _objectMoveBridge.schedule(draft);
  }

  @override
  void clearDraft() {
    _draftWallStart = null;
    _draftWallEnd = null;
    _draftWallArc = null;
    _draftOpening = null;
    _draftSurface = null;
    setObjectMoveDraft(null);
    notifyListeners();
  }

  /// Shared transient state for the Flutter painter and the Android renderer.
  /// Selection decisions stay in [ViewportInteractionController].
  void setSelectionRectangle(Rect? rectangle, {bool crossing = false}) {
    if (_selectionRectangle == rectangle &&
        _selectionRectangleCrossing == crossing) {
      return;
    }
    _selectionRectangle = rectangle;
    _selectionRectangleCrossing = rectangle == null ? false : crossing;
    notifyListeners();
    _selectionRectangleBridge.schedule(<String, Object?>{
      'left': rectangle?.left,
      'top': rectangle?.top,
      'right': rectangle?.right,
      'bottom': rectangle?.bottom,
      'crossing': _selectionRectangleCrossing,
    });
  }

  @override
  void setViewportSize(Size size) {
    if ((_viewportSize.width - size.width).abs() < 0.5 &&
        (_viewportSize.height - size.height).abs() < 0.5) {
      return;
    }

    final previousSize = _viewportSize;
    final shouldRefit = previousSize == Size.zero && (_scene != null);
    _viewportSize = size;

    if (shouldRefit) {
      _scheduleViewportRefit();
    } else {
      // Android's TextureView fits itself when its physical size changes.
      // Re-send Flutter's authoritative plan camera after that resize so the
      // first frame cannot use the stale pre-layout zoom.
      _scheduleNativeCameraSync();
    }
  }

  @override
  void panPlanBy(Offset delta) {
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
        _backend == RenderSceneViewportBackend.native) {
      // In native Android backend, native Filament & NativeSelectionOverlay
      // own live scene rendering. Do not dirty and rebuild Flutter widget trees
      // on every sample.
    } else {
      _scheduleCameraNotification();
    }
    _scheduleNativeCameraSync();
  }

  @override
  void zoomPlanBy(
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
        _backend == RenderSceneViewportBackend.native) {
      // In native Android backend, native Filament & NativeSelectionOverlay
      // own live scene rendering. Do not dirty and rebuild Flutter widget trees
      // on every sample.
    } else {
      _scheduleCameraNotification();
    }
    _scheduleNativeCameraSync();
  }

  @override
  void panAndZoomPlanBy({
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
        _backend == RenderSceneViewportBackend.native) {
      // In native Android backend, native Filament & NativeSelectionOverlay
      // own live scene rendering. Do not dirty and rebuild Flutter widget trees
      // on every sample.
    } else {
      _scheduleCameraNotification();
    }
    _scheduleNativeCameraSync();
  }

  @override
  void navigationGestureEnded() {
    _scheduleCameraNotification();
  }

  @override
  void orbitBy(Offset delta, Size viewportSize) {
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

  @override
  void panOrbitBy(Offset delta, Size viewportSize) {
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

  @override
  void zoomOrbit(double scaleDelta) {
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

  @override
  RenderScenePoint? screenToModelPlan(Offset localPosition, Size viewportSize) {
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
      padding: _planPadding,
    );
    return projection.unprojectPlan(localPosition);
  }

  @override
  Future<void> selectElement(String? elementId) async {
    await selectElements(
      elementId == null ? <String>{} : <String>{elementId},
      activeElementId: elementId,
    );
  }

  @override
  Future<void> selectElements(
    Set<String> elementIds, {
    String? activeElementId,
  }) async {
    final normalized = Set<String>.from(elementIds);
    final hadElementSelection = _selectedElementIds.isNotEmpty;
    final stableFallback = normalized.toList()..sort();
    final resolvedActive =
        activeElementId != null && normalized.contains(activeElementId)
            ? activeElementId
            : normalized.isEmpty
                ? null
                : normalized.contains(_activeElementId)
                    ? _activeElementId
                    : stableFallback.last;
    if (setEquals(_selectedElementIds, normalized) &&
        _activeElementId == resolvedActive) {
      return;
    }
    _selectedElementIds = normalized;
    _activeElementId = resolvedActive;
    _selectedLevelId = null;
    if (_projectionMode == RenderSceneProjectionMode.isometric) {
      if (!hadElementSelection && normalized.isNotEmpty) {
        _orbitCenterBeforeSelection = _orbitCenter;
      }
      _updateOrbitCenterForSelection(normalized);
    }
    notifyListeners();
    await _invokeLatest('setSelection', <String, Object?>{
      'ids': normalized.toList(),
      'activeId': resolvedActive,
    });
    setSelectionRectangle(null);
  }

  @override
  Future<void> selectLevel(int? levelId) async {
    if (_selectedLevelId == levelId &&
        (levelId != null || _selectedElementIds.isEmpty)) {
      return;
    }
    final nativeHighlightMustClear = _highlightedElementId != null;
    final hadElementSelection = _selectedElementIds.isNotEmpty;
    _selectedLevelId = levelId;
    _selectedElementIds = <String>{};
    _activeElementId = null;
    _highlightedElementId = null;
    if (_projectionMode == RenderSceneProjectionMode.isometric &&
        (levelId == null || hadElementSelection)) {
      _restoreOrbitCenterAfterSelection();
    }
    notifyListeners();
    await _invokeLatest('setSelection', <String, Object?>{
      'ids': const <String>[],
      'activeId': null,
      'levelId': levelId,
    });
    // `setSelection` clears the selection tint but intentionally does not
    // own hover/preview tint. Clear that native state explicitly before the
    // local null value makes [highlightElement] a no-op.
    if (nativeHighlightMustClear) {
      await _invokeLatest('highlightElement', null);
    }
  }

  /// Makes 3D orbit selection-aware without changing the active plan/elevation
  /// camera. A multi-selection orbits the centre of its combined bounds.
  void _updateOrbitCenterForSelection(Set<String> elementIds) {
    if (_projectionMode != RenderSceneProjectionMode.isometric) return;
    final scene = _scene;
    if (elementIds.isEmpty) {
      _restoreOrbitCenterAfterSelection();
      return;
    }
    if (scene == null) return;
    final selectedBounds = <RenderSceneBounds>[];
    for (final id in elementIds) {
      final elementId = int.tryParse(id);
      final object = scene.objectById(elementId);
      if (object != null && object.bounds.isFinite) {
        selectedBounds.add(object.bounds);
      }
    }
    if (selectedBounds.isNotEmpty) {
      _orbitCenter = RenderSceneBounds.union(selectedBounds).center;
    }
  }

  void _restoreOrbitCenterAfterSelection() {
    _orbitCenter = _orbitCenterBeforeSelection ??
        (_scene?.bounds.center ?? _sceneBounds.center);
    _orbitCenterBeforeSelection = null;
  }

  @override
  Future<void> highlightElement(String? elementId) async {
    if (_highlightedElementId == elementId) {
      return;
    }

    _highlightedElementId = elementId;
    notifyListeners();
    await _invokeLatest('highlightElement', elementId);
  }

  /// Delegates a 3D tap to Filament after keeping its coordinates independent
  /// of Android's physical-pixel and rotation transforms.
  Future<void> pickNativeAt(Offset localPosition, Size viewportSize) async {
    if (_projectionMode.is3D == false || viewportSize.isEmpty) {
      return;
    }
    await _invoke('pickNormalized', <String, double>{
      'x': (localPosition.dx / viewportSize.width).clamp(0.0, 1.0),
      'y': (localPosition.dy / viewportSize.height).clamp(0.0, 1.0),
    });
  }

  void _notifyViewportListeners() {
    notifyListeners();
  }

  /// Coalesce high-frequency pan/pinch samples to the display frame rate.
  ///
  /// Pointer events can arrive faster than Flutter can paint. Notifying every
  /// sample rebuilt the viewport and its Android platform-view wrapper several
  /// times per frame, which made planar navigation feel sticky on tablets.
  void _scheduleCameraNotification() {
    if (_cameraNotificationScheduled || _disposed || !hasListeners) return;
    _cameraNotificationScheduled = true;
    scheduleMicrotask(() {
      _cameraNotificationScheduled = false;
      if (!_disposed) notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _styleRegistry?.removeListener(_onStyleRegistryChanged);
    _cameraNotificationScheduled = false;
    _draftNotificationScheduled = false;
    _objectMoveBridge.dispose();
    _selectionRectangleBridge.dispose();
    _nativeCameraSyncPending = false;
    _nativeCameraSyncForceOrbitCamera = false;
    _cameraChanges.dispose();
    super.dispose();
  }

  void _scheduleDraftNotification() {
    if (_draftNotificationScheduled || _disposed || !hasListeners) return;
    _draftNotificationScheduled = true;
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _draftNotificationScheduled = false;
      if (!_disposed) notifyListeners();
    });
  }
}

/// Frame-coalesced single-in-flight sender for high-frequency MethodChannel
/// preview updates (e.g., object-move drag preview and selection marquee).
class _FrameCoalescedBridgeSender<T> {
  _FrameCoalescedBridgeSender(this._send);

  final Future<void> Function(T payload) _send;
  bool _scheduled = false;
  bool _pending = false;
  bool _sending = false;
  bool _disposed = false;
  late T _latestPayload;

  void schedule(T payload) {
    if (_disposed) return;
    _latestPayload = payload;
    _pending = true;
    _ensureScheduled();
  }

  void reset() {
    _pending = false;
  }

  void dispose() {
    _disposed = true;
    _scheduled = false;
    _pending = false;
  }

  void _ensureScheduled() {
    if (_scheduled || _disposed) return;
    _scheduled = true;
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _scheduled = false;
      if (!_disposed && _pending) {
        _flush();
      }
    });
  }

  void _flush() {
    if (_disposed || !_pending || _sending) return;
    _pending = false;
    final payload = _latestPayload;
    _sending = true;
    unawaited(
      _send(payload).whenComplete(() {
        _sending = false;
        if (_pending && !_disposed) {
          _ensureScheduled();
        }
      }),
    );
  }
}
