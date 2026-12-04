import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../../../core/application/concurrency/async_serial_queue.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/disciplines/bim_discipline.dart';
import 'render_scene_viewport_planar.dart';
import 'render_scene_viewport_projection.dart';
import 'frame_coalesced_bridge_sender.dart';
import 'render_scene_viewport_types.dart';
import '../../../../plugins/object_pattern_style/object_pattern_style_plugin.dart';
import '../../../../app/settings/app_settings_model.dart';

part 'render_scene_viewport_camera.dart';
part 'render_scene_viewport_display_modes.dart';
part 'render_scene_viewport_gestures.dart';
part 'render_scene_viewport_native.dart';
part 'render_scene_viewport_selection.dart';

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
  String? _selectedDatumGuideId;
  RenderScenePoint? _draftDatumStart;
  RenderScenePoint? _draftDatumEnd;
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
  late final FrameCoalescedBridgeSender<RenderSceneObjectMoveDraft?>
      _objectMoveBridge =
      FrameCoalescedBridgeSender<RenderSceneObjectMoveDraft?>(
    (pending) => _invoke('setObjectMovePreview', <String, Object?>{
      'elementId': pending?.object.elementId,
      'deltaX': pending?.delta.x ?? 0.0,
      'deltaY': pending?.delta.y ?? 0.0,
    }),
  );
  late final FrameCoalescedBridgeSender<Map<String, Object?>?>
      _selectionRectangleBridge =
      FrameCoalescedBridgeSender<Map<String, Object?>?>(
    (payload) => _invoke('setSelectionRectangle', payload),
  );
  late final FrameCoalescedBridgeSender<RenderSceneSurfaceDraft?>
      _surfaceDraftBridge =
      FrameCoalescedBridgeSender<RenderSceneSurfaceDraft?>(
    (draft) => _invoke('setDraftSurface', _surfaceDraftToPayload(draft)),
  );

  static Map<String, Object?>? _surfaceDraftToPayload(
      RenderSceneSurfaceDraft? draft) {
    if (draft == null) return null;
    return <String, Object?>{
      'kind': draft.kind,
      'closed': draft.closed,
      'boundarySketch': draft.boundarySketch,
      'committedPointCount': draft.committedPointCount,
      'label': draft.label,
      'areaSquareMeters': draft.areaSquareMeters,
      'points': draft.points
          .map((pt) => <String, Object?>{'x': pt.x, 'y': pt.y, 'z': pt.z})
          .toList(growable: false),
    };
  }

  @visibleForTesting
  static Map<String, Object?>? surfaceDraftToPayload(
          RenderSceneSurfaceDraft? draft) =>
      _surfaceDraftToPayload(draft);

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
  RenderSceneDisplayStyle _displayStyle = RenderSceneDisplayStyle.shaded;
  BimDiscipline _activeDiscipline = BimDiscipline.architecture;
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

  bool _shadowsEnabled = const ViewerAppSettings.defaults().dynamicShadows;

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

  void applySettings(ViewerAppSettings settings, {bool syncShadows = false}) {
    if (_settings == settings) return;
    final oldSettings = _settings;
    _settings = settings;
    if (syncShadows ||
        oldSettings.dynamicShadows != settings.dynamicShadows ||
        _shadowsEnabled != settings.dynamicShadows) {
      _shadowsEnabled = settings.dynamicShadows;
    }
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
          'edgeLineStyle': _settings.edgeLineStyle,
          'edgeLineWidth': _settings.edgeLineWidthPx,
          'sunAzimuthDegrees': _settings.sunAzimuthDegrees,
          'sunAltitudeDegrees': _settings.sunAltitudeDegrees,
          'shadowIntensity': _settings.shadowIntensity,
          'shadowSoftness': _settings.shadowSoftness,
          'sectionCutFillColor': _settings.sectionCutFillColor,
          'sectionCutEdgeWidth': _settings.sectionCutEdgeWidth,
          'sectionSunCutThrough': _settings.sectionSunCutThrough,
          'ambientLightIntensity': _settings.ambientLightIntensity,
          'edgeLineColorMode': _settings.edgeLineColorMode,
          'showSectionBoxFrame': _settings.showSectionBoxFrame,
        },
      ).catchError((_) {}),
    );
  }
  RenderScenePoint? _draftWallEnd;
  List<({RenderScenePoint start, RenderScenePoint end})>? _draftJoinedWalls;
  RenderSceneWallArcDraft? _draftWallArc;
  RenderSceneOpeningDraft? _draftOpening;
  RenderSceneSurfaceDraft? _draftSurface;
  RenderSceneStairDraft? _draftStair;
  RenderSceneObjectMoveDraft? _draftObjectMove;
  RenderSceneSection? _draftSection;
  RenderSceneCameraDraft? _draftCamera;
  double? _cameraFovOverride;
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

  String? get selectedDatumGuideId => _selectedDatumGuideId;

  RenderScenePoint? get draftDatumStart => _draftDatumStart;

  RenderScenePoint? get draftDatumEnd => _draftDatumEnd;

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

  BimDiscipline get activeDiscipline => _activeDiscipline;

  void setActiveDiscipline(BimDiscipline discipline) {
    if (_activeDiscipline == discipline) return;
    _activeDiscipline = discipline;
    notifyListeners();
    if (_backend == RenderSceneViewportBackend.native && _channel != null) {
      unawaited(_invokeNow('setActiveDiscipline', discipline.id));
    }
  }

  @override
  RenderSceneViewportTheme get viewportTheme => _viewportTheme;

  @override
  RenderSceneViewportBackend get backend => _backend;

  @override
  RenderSceneInteractionMode get interactionMode => _interactionMode;

  @override
  RenderScenePlanCameraState get planCamera => _planCamera;

  @override
  Size get viewportSize => _viewportSize;

  @override
  RenderSceneCameraState get camera {
    final effectiveFov = _cameraFovOverride ?? _settings.cameraFov;
    final cached = _cachedCameraState;
    if (cached != null &&
        cached.center == _orbitCenter &&
        cached.distance == _orbitDistance &&
        cached.yawRadians == _orbitYawRadians &&
        cached.pitchRadians == _orbitPitchRadians &&
        cached.zoomScale == _orbitZoomScale &&
        cached.fovDegrees == effectiveFov) {
      return cached;
    }
    return _cachedCameraState = RenderSceneCameraState(
      center: _orbitCenter,
      distance: _orbitDistance,
      yawRadians: _orbitYawRadians,
      pitchRadians: _orbitPitchRadians,
      zoomScale: _orbitZoomScale,
      fovDegrees: effectiveFov,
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
  List<({RenderScenePoint start, RenderScenePoint end})>? get draftJoinedWalls =>
      _draftJoinedWalls;

  @override
  RenderSceneWallArcDraft? get draftWallArc => _draftWallArc;

  @override
  RenderSceneOpeningDraft? get draftOpening => _draftOpening;

  @override
  RenderSceneSurfaceDraft? get draftSurface => _draftSurface;

  @override
  RenderSceneObjectMoveDraft? get draftObjectMove => _draftObjectMove;

  @override
  RenderSceneSection? get draftSection => _draftSection;

  RenderSceneCameraDraft? get draftCamera => _draftCamera;

  RenderSceneStairDraft? get draftStair => _draftStair;

  void setStairDraft(RenderSceneStairDraft? draft) {
    if (_draftStair == draft) return;
    _draftStair = draft;
    notifyListeners();
  }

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

  /// Invalidates any cached native 3D scene so that a subsequent switch from
  /// 2D to 3D does not restore a stale retained scene after authoring mutations.
  void invalidateRetainedNativeScene() {
    _nativeSceneRetained = false;
  }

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

  Future<bool> removeSceneElements(Set<int> elementIds) async {
    if (elementIds.isEmpty) return true;
    final currentScene = _scene;
    if (_backend == RenderSceneViewportBackend.native && _channel != null) {
      final removedNatively = await _runNativeBridgeBatch<bool>(() async {
        final channel = _channel;
        if (channel == null || _backend != RenderSceneViewportBackend.native) {
          return false;
        }
        try {
          return await channel.invokeMethod<bool>(
                'removeSceneElements',
                elementIds.toList(growable: false),
              ) ??
              false;
        } on MissingPluginException {
          return false;
        } on PlatformException {
          return false;
        }
      });
      if (!removedNatively) {
        return false;
      }
    }
    if (currentScene != null) {
      final remaining = currentScene.objects
          .where((o) => o.elementId == null || !elementIds.contains(o.elementId))
          .toList(growable: false);
      _scene = currentScene.copyWith(objects: remaining);
      _sceneRevision += 1;
      notifyListeners();
    }
    return true;
  }

  Future<bool> patchSceneElements({
    required Set<int> removedIds,
    required List<RenderSceneObject> updatedObjects,
    RenderScene? nextScene,
  }) async {
    if (removedIds.isEmpty && updatedObjects.isEmpty) return true;
    final currentScene = _scene;
    if (_backend == RenderSceneViewportBackend.native && _channel != null) {
      final isTopDown = _projectionMode == RenderSceneProjectionMode.topDown;
      final patchedNatively = await _runNativeBridgeBatch<bool>(() async {
        final channel = _channel;
        if (channel == null || _backend != RenderSceneViewportBackend.native) {
          return false;
        }
        try {
          return await channel.invokeMethod<bool>(
                'patchNativeSceneElements',
                <String, Object?>{
                  'removedIds': removedIds.toList(growable: false),
                  'updatedObjects': updatedObjects
                      .map((obj) => encodeNativeRenderSceneObject(
                            obj,
                            emptyMesh: isTopDown &&
                                (obj.kindKey == 'column' || obj.kindKey == 'proxy'),
                          ))
                      .toList(growable: false),
                },
              ) ??
              false;
        } on MissingPluginException {
          return false;
        } on PlatformException {
          return false;
        }
      });
      if (!patchedNatively) {
        return false;
      }
    }
    if (nextScene != null) {
      _scene = nextScene;
      _sceneRevision += 1;
      notifyListeners();
    } else if (currentScene != null) {
      final touchedIds = <int>{
        ...removedIds,
        for (final obj in updatedObjects)
          if (obj.elementId != null) obj.elementId!,
      };
      final remaining = currentScene.objects
          .where((o) => o.elementId == null || !touchedIds.contains(o.elementId))
          .toList(growable: false);
      _scene = currentScene.copyWith(objects: <RenderSceneObject>[
        ...remaining,
        ...updatedObjects,
      ]);
      _sceneRevision += 1;
      notifyListeners();
    }
    return true;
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
    _selectedDatumGuideId = null;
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
    _draftStair = null;
    _draftObjectMove = null;
    _draftSection = null;
    _draftCamera = null;
    _cameraFovOverride = null;
    _objectMoveBridge.reset();
    _selectionRectangle = null;
    _selectionRectangleCrossing = false;
    _selectionRectangleBridge.reset();

    notifyListeners();

    await _invoke('clearScene');
  }

  /// Releases native Filament buffers/cache without detaching the active
  /// SurfaceView or resetting Dart scene state during project switch.
  @override
  Future<void> releaseNativeGpuMemory() async {
    _nativeGeometryActive = false;
    _nativeSceneRetained = false;
    _nativeSceneLoaded = false;
    _nativeCacheRequest = null;
    _nativeCacheNeedsReplay = false;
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
    _cameraFovOverride = state.fovDegrees.clamp(20.0, 90.0);
    _cachedCameraState = null;
    notifyListeners();
    await _runNativeBridgeBatch<void>(
      () => _invokeNow(
        'setCamera',
        _nativeCameraPayload(forceOrbitCamera: true),
      ),
    );
  }

  Future<void> setCameraFov(double fovDegrees) async {
    final clamped = fovDegrees.clamp(20.0, 90.0);
    if ((_cameraFovOverride ?? _settings.cameraFov) == clamped) return;
    _cameraFovOverride = clamped;
    _cachedCameraState = null;
    notifyListeners();
    _scheduleNativeCameraSync(forceOrbitCamera: true);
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
  Future<void> setVisibleKinds(Set<String> kinds) => _setVisibleKinds(kinds);

  @override
  Future<void> setProjectionMode(RenderSceneProjectionMode mode) =>
      _setProjectionMode(mode);

  @override
  Future<void> setOrbitOrientation({
    required double yawRadians,
    required double pitchRadians,
  }) =>
      _setOrbitOrientation(
        yawRadians: yawRadians,
        pitchRadians: pitchRadians,
      );

  void previewOrbitOrientation({
    required double yawRadians,
    required double pitchRadians,
  }) =>
      _previewOrbitOrientation(
        yawRadians: yawRadians,
        pitchRadians: pitchRadians,
      );

  Future<void> resyncViewport() => _resyncViewport();

  @override
  Future<void> setOrbitProjectionStyle(RenderSceneOrbitProjectionStyle style) =>
      _setOrbitProjectionStyle(style);

  @override
  Future<void> setDisplayStyle(RenderSceneDisplayStyle style) =>
      _setDisplayStyle(style);

  @override
  Future<void> setViewportTheme(RenderSceneViewportTheme theme) =>
      _setViewportTheme(theme);

  Future<void> setSectionBox(RenderSceneBounds? bounds) => _setSectionBox(bounds);

  Future<void> setSectionView(RenderSceneSection? section) =>
      _setSectionView(section);

  @override
  Future<void> setBackend(RenderSceneViewportBackend backend) =>
      _setBackend(backend);

  @override
  Future<void> setInteractionMode(RenderSceneInteractionMode mode) =>
      _setInteractionMode(mode);
  @override
  void setWallDraft(
    RenderScenePoint? start,
    RenderScenePoint? end, {
    List<({RenderScenePoint start, RenderScenePoint end})>? joinedWalls,
  }) {
    _draftWallStart = start;
    _draftWallEnd = end;
    _draftJoinedWalls = joinedWalls;
    _draftWallArc = null;
    _scheduleDraftNotification();
  }

  @override
  void setWallArcDraft(RenderSceneWallArcDraft? draft) {
    _draftWallArc = draft;
    if (draft != null) {
      _draftWallStart = null;
      _draftWallEnd = null;
      _draftJoinedWalls = null;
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
    if (_draftSurface == draft) return;
    _draftSurface = draft;
    _scheduleDraftNotification();
    _surfaceDraftBridge.schedule(draft);
  }

  @override
  void setObjectMoveDraft(RenderSceneObjectMoveDraft? draft) {
    if (_draftObjectMove == draft) return;
    _draftObjectMove = draft;
    _scheduleDraftNotification();
    _objectMoveBridge.schedule(draft);
  }

  @override
  void setSectionDraft(RenderSceneSection? draft) {
    if (_draftSection == draft) return;
    _draftSection = draft;
    _scheduleDraftNotification();
  }

  void setCameraDraft(RenderSceneCameraDraft? draft) {
    if (_draftCamera == draft) return;
    _draftCamera = draft;
    _scheduleDraftNotification();
  }

  void setSelectedDatumGuideId(String? guideId) {
    if (_selectedDatumGuideId == guideId) return;
    _selectedDatumGuideId = guideId;
    notifyListeners();
  }

  void setDatumDraft(RenderScenePoint? start, RenderScenePoint? end) {
    if (_draftDatumStart == start && _draftDatumEnd == end) return;
    _draftDatumStart = start;
    _draftDatumEnd = end;
    _scheduleDraftNotification();
  }

  @override
  void clearDraft() {
    _draftWallStart = null;
    _draftWallEnd = null;
    _draftJoinedWalls = null;
    _draftWallArc = null;
    _draftOpening = null;
    _draftSurface = null;
    _surfaceDraftBridge.reset();
    _surfaceDraftBridge.schedule(null);
    _draftSection = null;
    _draftCamera = null;
    _draftDatumStart = null;
    _draftDatumEnd = null;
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
  @override
  void panPlanBy(Offset delta) => _panPlanBy(delta);

  @override
  void zoomPlanBy(
    double scaleDelta, {
    Offset? focalPoint,
    Size? viewportSize,
  }) =>
      _zoomPlanBy(
        scaleDelta,
        focalPoint: focalPoint,
        viewportSize: viewportSize,
      );

  @override
  void panAndZoomPlanBy({
    required Offset focalDelta,
    required double scaleDelta,
    required Offset focalPoint,
    required Size viewportSize,
  }) =>
      _panAndZoomPlanBy(
        focalDelta: focalDelta,
        scaleDelta: scaleDelta,
        focalPoint: focalPoint,
        viewportSize: viewportSize,
      );

  @override
  void navigationGestureEnded() => _scheduleCameraNotification();

  @override
  void orbitBy(Offset delta, Size viewportSize) =>
      _orbitBy(delta, viewportSize);

  @override
  void panOrbitBy(Offset delta, Size viewportSize) =>
      _panOrbitBy(delta, viewportSize);

  @override
  void zoomOrbit(double scaleDelta) => _zoomOrbit(scaleDelta);

  @override
  RenderScenePoint? screenToModelPlan(
    Offset localPosition,
    Size viewportSize,
  ) =>
      _screenToModelPlan(localPosition, viewportSize);

  @override
  Future<void> selectElement(String? elementId) => _selectElement(elementId);

  @override
  Future<void> selectElements(
    Set<String> elementIds, {
    String? activeElementId,
  }) =>
      _selectElements(elementIds, activeElementId: activeElementId);

  @override
  Future<void> selectLevel(int? levelId) => _selectLevel(levelId);

  @override
  Future<void> highlightElement(String? elementId) =>
      _highlightElement(elementId);

  Future<void> pickNativeAt(Offset localPosition, Size viewportSize) =>
      _pickNativeAt(localPosition, viewportSize);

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
    _surfaceDraftBridge.dispose();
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

