import 'dart:async';

import '../../../app/settings/app_settings_model.dart';
import '../domain/viewer_project_item.dart';
import '../domain/viewport_models.dart';
import 'viewer_change_notifier.dart';
import 'viewer_ports.dart';

/// Coordinates active viewport state across lighting, environment, materials,
/// spatial library, floors, model transform, presentation, and media export.
class ViewportSessionController extends ViewerChangeNotifier {
  ViewportSessionController({
    required ViewportChannelGateway gateway,
    required LibraryAssetFilePicker libraryAssetPicker,
    this.onMessage,
  })  : _gateway = gateway,
        _libraryAssetPicker = libraryAssetPicker;

  final ViewportChannelGateway _gateway;
  final LibraryAssetFilePicker _libraryAssetPicker;
  final void Function(String message)? onMessage;

  ViewerProjectItem? _activeProject;
  int? _viewId;
  ViewportInspector? _inspector;
  bool _presentationMode = false;
  bool _exportingVideo = false;
  bool _exportCooling = false;
  double _exportProgress = 0.0;
  String _exportResolution = '1080p';
  int _exportDuration = 10;

  // Material state
  final List<void Function()> _materialDragListeners = <void Function()>[];
  bool _applyingMaterial = false;
  bool _draggingMaterial = false;
  Timer? _materialPreviewTimer;
  String? _materialPreviewPreset;
  double _materialPreviewX = -1.0;
  double _materialPreviewY = -1.0;
  double _materialPreviewActiveX = -1.0;
  double _materialPreviewActiveY = -1.0;
  bool _materialPreviewShown = false;
  bool _materialPreviewInFlight = false;
  bool _materialDropPending = false;
  String? _materialError;
  List<ViewportMaterialPreset> _materialPresets =
      const <ViewportMaterialPreset>[];
  ViewportMaterialSelection? _materialSelection;

  // Lighting state
  ViewportLighting _lighting = ViewportLighting();
  InteriorLightsSnapshot _interiorLights = const InteriorLightsSnapshot();
  bool _lightBrowseMode = false;
  Timer? _lightingPreviewTimer;
  bool _lightingPreviewActive = false;
  bool _lightingInFlight = false;
  bool _lightingPending = false;
  bool _lightingPendingRebake = false;
  bool _lightingPendingInteractive = false;

  // Floors state
  FloorExplorerState _floors = const FloorExplorerState();
  DateTime _lastExplodePush = DateTime.fromMillisecondsSinceEpoch(0);

  // Move / root transform state
  bool _moveDragMode = false;
  ModelTransformState _modelTransform = const ModelTransformState();
  DateTime _lastMovePush = DateTime.fromMillisecondsSinceEpoch(0);

  // Library state
  LibraryStateSnapshot _libraryState = const LibraryStateSnapshot();
  String? _libraryPlaceAssetId;
  bool _libraryMultiStamp = false;
  bool _libraryMoveSelected = false;
  bool _draggingLibrary = false;

  int? get viewId => _viewId;
  ViewportInspector? get inspector => _inspector;
  bool get materialsOpen => _inspector == ViewportInspector.materials;
  bool get libraryOpen => _inspector == ViewportInspector.library;
  bool get floorsOpen => _inspector == ViewportInspector.floors;
  bool get moveOpen => _inspector == ViewportInspector.move;
  bool get presentationMode => _presentationMode;
  bool get exportingVideo => _exportingVideo;
  bool get exportCooling => _exportCooling;
  double get exportProgress => _exportProgress;
  String get exportResolution => _exportResolution;
  int get exportDuration => _exportDuration;

  bool get applyingMaterial => _applyingMaterial;
  bool get draggingMaterial => _draggingMaterial;
  void addMaterialDragListener(void Function() listener) {
    if (!isDisposed) _materialDragListeners.add(listener);
  }

  void removeMaterialDragListener(void Function() listener) {
    _materialDragListeners.remove(listener);
  }

  void _notifyMaterialDragListeners() {
    if (isDisposed || _materialDragListeners.isEmpty) return;
    for (final listener in List<void Function()>.of(_materialDragListeners)) {
      if (!isDisposed) listener();
    }
  }
  String? get materialError => _materialError;
  List<ViewportMaterialPreset> get materialPresets => _materialPresets;
  ViewportMaterialSelection? get materialSelection => _materialSelection;

  ViewportLighting get lighting => _lighting;
  InteriorLightsSnapshot get interiorLights => _interiorLights;
  bool get lightBrowseMode => _lightBrowseMode;
  FloorExplorerState get floors => _floors;
  bool get moveDragMode => _moveDragMode;
  ModelTransformState get modelTransform => _modelTransform;

  LibraryStateSnapshot get libraryState => _libraryState;
  String? get libraryPlaceAssetId => _libraryPlaceAssetId;
  bool get libraryMultiStamp => _libraryMultiStamp;
  bool get libraryMoveSelected => _libraryMoveSelected;
  bool get draggingLibrary => _draggingLibrary;

  void resetForProject(ViewerProjectItem project) {
    _cancelLightingTimer();
    _gateway.detachView();
    _activeProject = project;
    _inspector = null;
    _presentationMode = false;
    _exportingVideo = false;
    _exportCooling = false;
    _exportProgress = 0.0;
    _viewId = null;
    _materialSelection = null;
    _materialError = null;
    _applyingMaterial = false;
    final dragChanged = _draggingMaterial;
    _draggingMaterial = false;
    _materialPreviewTimer?.cancel();
    _materialPreviewTimer = null;
    _materialPreviewPreset = null;
    _materialPreviewX = -1.0;
    _materialPreviewY = -1.0;
    _materialPreviewActiveX = -1.0;
    _materialPreviewActiveY = -1.0;
    _materialPreviewShown = false;
    _materialPreviewInFlight = false;
    _materialDropPending = false;
    _lighting = ViewportLighting();
    _interiorLights = const InteriorLightsSnapshot();
    _lightBrowseMode = false;
    _floors = const FloorExplorerState();
    _moveDragMode = false;
    _modelTransform = const ModelTransformState();
    _libraryState = const LibraryStateSnapshot();
    _libraryPlaceAssetId = null;
    _libraryMultiStamp = false;
    _libraryMoveSelected = false;
    _draggingLibrary = false;
    if (dragChanged) _notifyMaterialDragListeners();
    notifyListeners();
  }

  void closeProject() {
    _cancelLightingTimer();
    _gateway.detachView();
    _activeProject = null;
    _viewId = null;
    notifyListeners();
  }

  void attachPlatformView(ViewerProjectItem project, int viewId) {
    if (isDisposed || _activeProject != project) return;
    _viewId = viewId;
    _gateway.attachView(
      viewId,
      onMaterialSelection: (payload) {
        if (isDisposed || !materialsOpen) return;
        _materialSelection = payload == null
            ? null
            : ViewportMaterialSelection.fromMessage(payload);
        _materialError = null;
        notifyListeners();
      },
      onLibraryState: _applyLibraryStateMap,
      onInteriorLightsState: _applyInteriorLightsMap,
    );
    notifyListeners();
    if (!project.isExterior) {
      unawaited(_syncInteriorSun(viewId));
      unawaited(_syncInteriorLights(viewId));
    }
  }

  void _applyInteriorLightsMap(Map<Object?, Object?> payload) {
    if (isDisposed) return;
    _interiorLights = InteriorLightsSnapshot.fromMap(payload);
    notifyListeners();
  }

  Future<void> _syncInteriorLights(int viewId) async {
    final snap = await _gateway.getInteriorLights();
    if (isDisposed || viewId != _viewId || snap == null) return;
    _interiorLights = InteriorLightsSnapshot.fromMap(snap);
    notifyListeners();
  }

  Future<void> setInteriorLightsMode(String mode) async {
    final snap = await _gateway.setInteriorLightsMode(mode);
    if (!isDisposed && snap != null) _applyInteriorLightsMap(snap);
  }

  Future<void> toggleInteriorLightPlaceCategory(String category) async {
    final next = _interiorLights.placingCategory == category ? null : category;
    await setInteriorLightPlaceCategory(next);
  }

  Future<void> setInteriorLightPlaceCategory(String? category) async {
    final snap = await _gateway.setInteriorLightPlaceMode(
      category,
      browseMode: category == null && _lightBrowseMode,
    );
    if (!isDisposed && snap != null) _applyInteriorLightsMap(snap);
  }

  Future<void> setLightBrowseMode(bool enabled) async {
    _lightBrowseMode = enabled;
    notifyListeners();
    final snap = await _gateway.setInteriorLightPlaceMode(
      enabled ? null : _interiorLights.placingCategory,
      browseMode: enabled,
    );
    if (!isDisposed && snap != null) _applyInteriorLightsMap(snap);
  }

  Future<void> addInteriorLightAtCamera(String category) async {
    final snap = await _gateway.addInteriorLightAtCamera(category);
    if (!isDisposed && snap != null) _applyInteriorLightsMap(snap);
  }

  Future<void> selectInteriorLight(String? id) async {
    final snap = await _gateway.selectInteriorLight(id);
    if (!isDisposed && snap != null) _applyInteriorLightsMap(snap);
  }

  Future<void> updateInteriorLight({
    required String id,
    bool? enabled,
    bool? castShadows,
    double? intensity,
    int? kelvin,
    double? outerConeDeg,
    double? py,
    String? category,
  }) async {
    final snap = await _gateway.updateInteriorLight(<String, Object?>{
      'id': id,
      if (enabled != null) 'enabled': enabled,
      if (castShadows != null) 'castShadows': castShadows,
      if (intensity != null) 'intensity': intensity,
      if (kelvin != null) 'kelvin': kelvin,
      if (outerConeDeg != null) 'outerConeDeg': outerConeDeg,
      if (py != null) 'py': py,
      if (category != null) 'category': category,
    });
    if (!isDisposed && snap != null) _applyInteriorLightsMap(snap);
  }

  Future<void> updateInteriorLightCategory({
    required String category,
    bool? enabled,
    double? intensity,
    int? kelvin,
  }) async {
    final snap = await _gateway.updateInteriorLightCategory(<String, Object?>{
      'category': category,
      if (enabled != null) 'enabled': enabled,
      if (intensity != null) 'intensity': intensity,
      if (kelvin != null) 'kelvin': kelvin,
    });
    if (!isDisposed && snap != null) _applyInteriorLightsMap(snap);
  }

  Future<void> duplicateInteriorLight(String id) async {
    final snap = await _gateway.duplicateInteriorLight(id);
    if (!isDisposed && snap != null) _applyInteriorLightsMap(snap);
  }

  Future<void> deleteInteriorLight(String id) async {
    final snap = await _gateway.deleteInteriorLight(id);
    if (!isDisposed && snap != null) _applyInteriorLightsMap(snap);
  }

  Future<void> clearUserInteriorLights() async {
    final snap = await _gateway.clearUserInteriorLights();
    if (!isDisposed && snap != null) _applyInteriorLightsMap(snap);
  }

  Future<void> syncOrbitPreferences(ViewerAppSettings settings) async {
    if (_activeProject == null) return;
    await _gateway.setOrbitPreferences(<String, Object>{
      'orbitMode': settings.orbitMode,
      'orbitSensitivity': settings.orbitSensitivity,
      'invertZoom': settings.invertZoom,
      'invertHorizontalOrbit': settings.invertHorizontalOrbit,
      'cameraFov': settings.cameraFov,
    });
  }

  Future<void> _syncInteriorSun(int viewId) async {
    final angles = await _gateway.getSunAngles();
    if (isDisposed || viewId != _viewId || angles == null) return;
    _lighting.azimuth = angles['azimuth'] ?? _lighting.azimuth;
    _lighting.altitude = angles['altitude'] ?? _lighting.altitude;
    notifyListeners();
  }

  void previewLighting() {
    _lightingPreviewActive = true;
    _lightingPreviewTimer ??= Timer(const Duration(milliseconds: 80), () {
      _lightingPreviewTimer = null;
      unawaited(applyLighting(interactive: true));
    });
  }

  void commitLighting(bool shadows) {
    _lightingPreviewTimer?.cancel();
    _lightingPreviewTimer = null;
    _lightingPreviewActive = false;
    unawaited(applyLighting(reBakeShadows: shadows));
  }

  void leaveLighting() {
    if (_lightingPreviewActive) commitLighting(true);
  }

  Future<void> applyLighting({
    bool reBakeShadows = false,
    bool interactive = false,
  }) async {
    if (isDisposed || _activeProject == null) return;
    if (_lightingInFlight) {
      _lightingPending = true;
      _lightingPendingRebake = _lightingPendingRebake || reBakeShadows;
      _lightingPendingInteractive = interactive;
      return;
    }
    _lightingInFlight = true;
    try {
      await _gateway.setLighting(
        _lighting.message(interactive: interactive, rebake: reBakeShadows),
      );
    } finally {
      _lightingInFlight = false;
      if (_lightingPending && !isDisposed) {
        final nextRebake = _lightingPendingRebake;
        final nextInteractive = _lightingPendingInteractive;
        _lightingPending = false;
        _lightingPendingRebake = false;
        _lightingPendingInteractive = false;
        unawaited(applyLighting(
          reBakeShadows: nextRebake,
          interactive: nextInteractive,
        ));
      }
    }
  }

  void applyGround(String surface) => unawaited(_gateway.setGround(surface));
  void applyBackgroundCity(bool enabled) =>
      unawaited(_gateway.setBackgroundCity(enabled));
  void applyCityConfig(Map<String, Object> config) =>
      unawaited(_gateway.setCityConfig(config));
  void applyInteriorBackdrop(String mode) =>
      unawaited(_gateway.setInteriorBackdrop(mode));
  void applyWind(Map<String, Object> config) =>
      unawaited(_gateway.setWind(config));
  void applyGrass(Map<String, Object> config) =>
      unawaited(_gateway.setGrass(config));
  void applyTreeDensity(double density) =>
      unawaited(_gateway.setTreeDensity(density));
  void applyTreeHeight(double height) =>
      unawaited(_gateway.setTreeHeight(height));
  void applyTreeFamily(String family) =>
      unawaited(_gateway.setTreeFamily(family));

  void setLandscapeZoneMode({
    required String mode,
    required double width,
    required double grassDensity,
    required double treeDensity,
  }) {
    unawaited(_gateway.setLandscapeZoneMode(<String, Object?>{
      'enabled': true,
      'mode': mode,
      'width': width,
      'grassDensity': grassDensity,
      'treeDensity': treeDensity,
    }));
  }

  void clearLandscapeZone() => unawaited(_gateway.clearLandscapeZone());

  Future<void> setClayRender(bool enabled) async {
    _lighting.clayRender = enabled;
    notifyListeners();
    await _gateway.setClayRender(enabled);
  }

  void toggleInspector(ViewportInspector inspector) {
    if (_exportingVideo) return;
    leaveLighting();
    if (inspector == ViewportInspector.materials) {
      unawaited(_toggleMaterials());
      return;
    }
    final opening = _inspector != inspector;
    if (materialsOpen) {
      unawaited(_gateway.setMaterialMode(false));
    }
    if (moveOpen && (!opening || inspector != ViewportInspector.move)) {
      unawaited(setMoveDragMode(false));
    }
    if (libraryOpen && (!opening || inspector != ViewportInspector.library)) {
      unawaited(syncLibraryMode(
        placeAssetId: null,
        browseMode: false,
        moveSelected: false,
      ));
    }
    if ((!opening || inspector != ViewportInspector.lighting) &&
        (_interiorLights.placingCategory != null || _lightBrowseMode)) {
      _lightBrowseMode = false;
      unawaited(_gateway.setInteriorLightPlaceMode(null, browseMode: false));
    }
    _inspector = opening ? inspector : null;
    final dragChanged = _draggingMaterial;
    _draggingMaterial = false;
    if (!opening || inspector != ViewportInspector.library) {
      _libraryPlaceAssetId = null;
      _libraryMoveSelected = false;
    }
    if (dragChanged) _notifyMaterialDragListeners();
    notifyListeners();

    if (opening && inspector == ViewportInspector.floors) {
      unawaited(refreshFloors());
    } else if (opening && inspector == ViewportInspector.move) {
      unawaited(refreshModelTransform());
    } else if (opening && inspector == ViewportInspector.library) {
      unawaited(_openLibraryInspector());
    }
  }

  void onViewsOpened() {
    leaveLighting();
    if (materialsOpen) {
      unawaited(_gateway.setMaterialMode(false));
    }
    if (_moveDragMode) {
      unawaited(setMoveDragMode(false));
    }
    _inspector = null;
    notifyListeners();
  }

  void onWalkChanged(bool walkActive) {
    if (walkActive && _moveDragMode) {
      _moveDragMode = false;
      notifyListeners();
    }
  }

  // Materials
  Future<void> _toggleMaterials() async {
    if (_viewId == null || _applyingMaterial || _draggingMaterial) return;
    final attachedViewId = _viewId;
    final opening = !materialsOpen;
    final previous = _inspector;
    final messages = opening ? await _gateway.getMaterialCatalog() : null;
    if (isDisposed || attachedViewId != _viewId || previous != _inspector) {
      return;
    }
    await _gateway.setMaterialMode(opening);
    if (isDisposed || attachedViewId != _viewId) return;
    if (previous != _inspector) {
      if (opening && !materialsOpen) await _gateway.setMaterialMode(false);
      return;
    }
    if (opening && _moveDragMode) {
      unawaited(setMoveDragMode(false));
    }
    _inspector = opening ? ViewportInspector.materials : null;
    _materialSelection = null;
    _materialError = null;
    if (messages != null) {
      _materialPresets = messages
          .map(ViewportMaterialPreset.fromMessage)
          .toList(growable: false);
    }
    notifyListeners();
  }

  Future<void> applyMaterial(String? preset) async {
    final selected = _materialSelection;
    if (selected == null) return;
    await _submitMaterial(
      'apply',
      <String, Object?>{'material': selected.id, 'preset': preset},
      expectedSelection: selected.id,
    );
  }

  Future<String?> createCustomMaterial(Map<String, Object?> definition) async {
    if (_viewId == null) return null;
    final result = await _gateway.invokeMaterial('create', definition);
    if (isDisposed || result == null) return null;
    final id = result['id'] as String?;
    final messages = await _gateway.getMaterialCatalog();
    if (isDisposed) return id;
    if (messages != null) {
      _materialPresets = messages
          .map(ViewportMaterialPreset.fromMessage)
          .toList(growable: false);
    }
    notifyListeners();
    if (id != null && _materialSelection != null) {
      await applyMaterial(id);
    }
    return id;
  }

  void adjustMaterialFinish(Map<String, double> finish) {
    final selected = _materialSelection;
    if (selected == null || selected.preset == null) return;
    unawaited(_submitMaterial(
      'apply',
      <String, Object?>{
        'material': selected.id,
        'preset': selected.preset,
        'finish': finish,
      },
      expectedSelection: selected.id,
    ));
  }

  void setMaterialDrag(bool active) {
    if (!active && !_materialDropPending) cancelMaterialPreview();
    if (_draggingMaterial != active) {
      _draggingMaterial = active;
      _notifyMaterialDragListeners();
    }
  }

  void previewMaterialAtNormalized(String presetId, double nx, double ny) {
    if (_viewId == null || !_draggingMaterial || _materialDropPending) return;
    // Keep floating card motion 100% decoupled from the 3D viewport: while the
    // finger glides across the screen, skip synchronous raycasts and trigger a
    // single background preview once the finger dwells over a surface (~85ms).
    if (_materialPreviewShown &&
        ((_materialPreviewActiveX - nx).abs() > 0.025 ||
            (_materialPreviewActiveY - ny).abs() > 0.025)) {
      _materialPreviewShown = false;
      _materialPreviewActiveX = -1.0;
      _materialPreviewActiveY = -1.0;
      unawaited(
          _gateway.invokeMaterial('cancelPreview', const <String, Object?>{}));
    }
    _materialPreviewPreset = presetId;
    _materialPreviewX = nx;
    _materialPreviewY = ny;
    _materialPreviewTimer?.cancel();
    _materialPreviewTimer = Timer(const Duration(milliseconds: 85), () {
      _materialPreviewTimer = null;
      if (isDisposed ||
          !_draggingMaterial ||
          _materialDropPending ||
          _viewId == null ||
          _materialPreviewInFlight) {
        return;
      }
      final targetX = _materialPreviewX;
      final targetY = _materialPreviewY;
      final targetPreset = _materialPreviewPreset;
      if (targetPreset == null || targetX < 0 || targetY < 0) return;
      _materialPreviewInFlight = true;
      unawaited(_gateway.invokeMaterial('preview', <String, Object?>{
        'preset': targetPreset,
        'x': targetX,
        'y': targetY,
      }).then((result) {
        if (!isDisposed && _draggingMaterial && result != null) {
          _materialPreviewShown = true;
          _materialPreviewActiveX = targetX;
          _materialPreviewActiveY = targetY;
        }
      }).whenComplete(() => _materialPreviewInFlight = false));
    });
  }

  void cancelMaterialPreview() {
    _materialPreviewTimer?.cancel();
    _materialPreviewTimer = null;
    _materialPreviewPreset = null;
    _materialPreviewX = -1.0;
    _materialPreviewY = -1.0;
    _materialPreviewActiveX = -1.0;
    _materialPreviewActiveY = -1.0;
    final wasShown = _materialPreviewShown;
    _materialPreviewShown = false;
    if (_viewId != null && (wasShown || _materialPreviewInFlight)) {
      unawaited(
          _gateway.invokeMaterial('cancelPreview', const <String, Object?>{}));
    }
  }

  void dropMaterialAtNormalized(String presetId, double nx, double ny) {
    _materialPreviewTimer?.cancel();
    _materialPreviewTimer = null;
    _materialDropPending = true;
    _materialPreviewShown = false;
    _materialPreviewActiveX = -1.0;
    _materialPreviewActiveY = -1.0;
    _materialPreviewPreset = null;
    _materialPreviewX = -1.0;
    _materialPreviewY = -1.0;
    unawaited(_submitMaterial('drop', <String, Object?>{
      'preset': presetId,
      'x': nx,
      'y': ny,
    }).then((ok) {
      _materialDropPending = false;
      if (!ok) cancelMaterialPreview();
    }, onError: (_, __) {
      _materialDropPending = false;
      cancelMaterialPreview();
    }));
  }

  Future<bool> _submitMaterial(
    String method,
    Map<String, Object?> arguments, {
    int? expectedSelection,
  }) async {
    final attachedViewId = _viewId;
    if (attachedViewId == null) return false;
    if (_applyingMaterial && method != 'apply' && method != 'drop') {
      return false;
    }
    _applyingMaterial = true;
    _materialError = null;
    notifyListeners();

    final result = await _gateway.invokeMaterial(method, arguments);
    if (isDisposed || attachedViewId != _viewId) return false;
    _applyingMaterial = false;
    var ok = false;
    if (expectedSelection == null ||
        _materialSelection?.id == expectedSelection) {
      if (result != null) {
        _materialSelection = ViewportMaterialSelection.fromMessage(result);
        ok = true;
      } else {
        _materialError = method == 'drop'
            ? 'Bu nuqtada material qo‘llanadigan model yuzasi topilmadi.'
            : 'Bu yuzaga materialni qo‘llab bo‘lmadi.';
      }
    }
    notifyListeners();
    return ok;
  }

  // Library
  Future<void> _openLibraryInspector() async {
    await syncLibraryMode(
      placeAssetId: _libraryPlaceAssetId,
      browseMode: true,
      moveSelected: _libraryMoveSelected,
    );
    final snap = await _gateway.libraryGetState();
    if (!isDisposed && snap != null) {
      _libraryState = LibraryStateSnapshot.fromMap(snap);
      notifyListeners();
    }
  }

  Future<void> syncLibraryMode({
    String? placeAssetId,
    bool? multiStamp,
    bool? browseMode,
    bool? moveSelected,
  }) =>
      _gateway.librarySetMode(<String, Object?>{
        'placeAssetId': placeAssetId,
        'multiStamp': multiStamp ?? _libraryMultiStamp,
        'browseMode': browseMode ?? libraryOpen,
        'moveSelected': moveSelected ?? _libraryMoveSelected,
      });

  void _applyLibraryStateMap(Map<Object?, Object?> map) {
    final snap = LibraryStateSnapshot.fromMap(map);
    _libraryState = snap;
    if (!_libraryMultiStamp && snap.selected != null) {
      _libraryPlaceAssetId = null;
    }
    notifyListeners();
  }

  void setLibraryDrag(bool active) {
    if (_draggingLibrary != active) {
      _draggingLibrary = active;
      notifyListeners();
    }
  }

  void dropLibraryAssetAtNormalized(String assetId, double nx, double ny) {
    unawaited(_gateway.libraryDropAt(assetId: assetId, x: nx, y: ny));
  }

  void selectLibraryPlaceAsset(String? id) {
    _libraryPlaceAssetId = id;
    if (id != null) _libraryMoveSelected = false;
    notifyListeners();
    unawaited(syncLibraryMode(
      placeAssetId: id,
      browseMode: true,
      moveSelected: false,
    ));
  }

  void setLibraryMultiStamp(bool multi) {
    _libraryMultiStamp = multi;
    notifyListeners();
    unawaited(syncLibraryMode(
      placeAssetId: _libraryPlaceAssetId,
      multiStamp: multi,
      browseMode: true,
    ));
  }

  void setLibraryMoveSelected(bool move) {
    _libraryMoveSelected = move;
    if (move) _libraryPlaceAssetId = null;
    notifyListeners();
    unawaited(syncLibraryMode(
      placeAssetId: move ? null : _libraryPlaceAssetId,
      browseMode: true,
      moveSelected: move,
    ));
  }

  Future<void> quickDropLibraryAtCamera(String assetId) async {
    final snap = await _gateway.libraryPlaceAtCamera(assetId);
    if (!isDisposed && snap != null) _applyLibraryStateMap(snap);
  }

  Future<void> runLibraryBulkTest(String assetId, int count) async {
    final snap =
        await _gateway.libraryPlaceBulkTest(assetId: assetId, count: count);
    if (!isDisposed && snap != null) _applyLibraryStateMap(snap);
  }

  Future<void> runLibraryUniqueStressTest(int count) async {
    final snap = await _gateway.libraryPlaceUniqueTest(count);
    if (!isDisposed && snap != null) _applyLibraryStateMap(snap);
  }

  Future<void> placeLibraryShowcase() async {
    final snap = await _gateway.libraryPlaceShowcase();
    if (!isDisposed && snap != null) _applyLibraryStateMap(snap);
  }

  Future<void> importLibraryAsset() async {
    try {
      final selection = await _libraryAssetPicker.pickLibraryAsset();
      if (selection == null) return;
      try {
        final res = await _gateway.libraryImportFile(selection.path);
        if (isDisposed || res == null) return;
        final imported = res['imported'] as Map<Object?, Object?>?;
        final stateMap = res['state'] as Map<Object?, Object?>?;
        if (stateMap != null) _applyLibraryStateMap(stateMap);
        if (imported != null) {
          onMessage?.call(
              'Kutubxonaga qo‘shildi: ${imported['title'] ?? 'Yangi model'}');
        } else {
          onMessage?.call('Faqat .lumenasset yoki .glb faylni tanlang');
        }
      } finally {
        await selection.cleanup();
      }
    } catch (e) {
      onMessage?.call('Import xatosi: $e');
    }
  }

  Future<void> deleteUserLibraryAsset(String id) async {
    final res = await _gateway.libraryDeleteUserAsset(id);
    final s = res?['state'] as Map<Object?, Object?>?;
    if (!isDisposed && s != null) _applyLibraryStateMap(s);
  }

  Future<void> updateSelectedLibraryTransform({
    double? y,
    double? rotY,
    double? scale,
    bool persist = false,
  }) async {
    final snap = await _gateway.libraryUpdateTransform(<String, Object?>{
      if (y != null) 'y': y,
      if (rotY != null) 'rotY': rotY,
      if (scale != null) 'scale': scale,
      'persist': persist,
    });
    if (!isDisposed && snap != null) _applyLibraryStateMap(snap);
  }

  Future<void> duplicateSelectedLibraryAsset() async {
    final snap = await _gateway.libraryDuplicateSelected();
    if (!isDisposed && snap != null) _applyLibraryStateMap(snap);
  }

  Future<void> deleteSelectedLibraryAsset() async {
    _libraryMoveSelected = false;
    notifyListeners();
    await syncLibraryMode(moveSelected: false);
    final snap = await _gateway.libraryDeleteSelected();
    if (!isDisposed && snap != null) _applyLibraryStateMap(snap);
  }

  Future<void> clearLibrarySelection() async {
    _libraryMoveSelected = false;
    notifyListeners();
    await syncLibraryMode(moveSelected: false);
    final snap = await _gateway.librarySelect(null);
    if (!isDisposed && snap != null) _applyLibraryStateMap(snap);
  }

  Future<void> clearAllLibraryAssets() async {
    _libraryMoveSelected = false;
    notifyListeners();
    await syncLibraryMode(moveSelected: false);
    final snap = await _gateway.libraryClearAll();
    if (!isDisposed && snap != null) _applyLibraryStateMap(snap);
  }

  // Floors
  Future<void> refreshFloors() async {
    final attachedViewId = _viewId;
    if (attachedViewId == null) return;
    final info = await _gateway.getFloors();
    final labels = (info?['labels'] as List?)?.whereType<String>().toList() ??
        const <String>[];
    final sel = (info?['selected'] as num?)?.toInt();
    final exp = (info?['explode'] as num?)?.toDouble() ?? 0.0;
    if (isDisposed || attachedViewId != _viewId || !floorsOpen) return;
    _floors = FloorExplorerState(
      labels: labels,
      selectedFloor: sel,
      explode: exp,
    );
    notifyListeners();
  }

  Future<void> setFloorExplode(double amount) async {
    _floors = _floors.copyWith(explode: amount);
    notifyListeners();
    await _gateway.setFloorExplode(amount);
  }

  void onFloorExplodeChanged(double amount) {
    _floors = _floors.copyWith(explode: amount);
    notifyListeners();
    final now = DateTime.now();
    if (now.difference(_lastExplodePush).inMilliseconds >= 45) {
      _lastExplodePush = now;
      unawaited(_gateway.setFloorExplode(amount));
    }
  }

  Future<void> selectFloor(int? index) async {
    _floors = _floors.copyWith(selectedFloor: index);
    notifyListeners();
    await _gateway.selectFloor(index);
  }

  Future<void> enterSelectedFloor() async {
    final idx = _floors.selectedFloor ?? 0;
    await _gateway.enterFloor(idx);
    if (!isDisposed) {
      _inspector = null;
      _floors = _floors.copyWith(explode: 0.0);
      notifyListeners();
    }
  }

  // Model transform
  void applyModelTransformMap(Map<Object?, Object?> info) {
    _modelTransform = _modelTransform.mergeMap(info);
    notifyListeners();
  }

  Future<void> refreshModelTransform() async {
    final attachedViewId = _viewId;
    if (attachedViewId == null) return;
    final info = await _gateway.getModelTransform();
    if (isDisposed || attachedViewId != _viewId || info == null) return;
    applyModelTransformMap(info);
  }

  Future<void> setMoveDragMode(bool enabled) async {
    _moveDragMode = enabled;
    notifyListeners();
    await _gateway.setMoveMode(enabled);
  }

  void updateModelTransformLocal({
    double? x,
    double? y,
    double? z,
    double? rotY,
    bool persist = false,
    bool force = false,
  }) {
    _modelTransform = _modelTransform.copyWith(x: x, y: y, z: z, rotY: rotY);
    notifyListeners();
    final now = DateTime.now();
    if (!force && now.difference(_lastMovePush).inMilliseconds < 24) return;
    _lastMovePush = now;
    unawaited(_gateway.setModelTransform(<String, Object>{
      'x': _modelTransform.x,
      'y': _modelTransform.y,
      'z': _modelTransform.z,
      'rotY': _modelTransform.rotY,
      'persist': persist,
    }));
  }

  Future<void> snapModelToGround() async {
    final info = await _gateway.snapModelToGround();
    if (!isDisposed && info != null) applyModelTransformMap(info);
  }

  Future<void> resetModelTransform() async {
    final info = await _gateway.resetModelTransform();
    if (!isDisposed && info != null) applyModelTransformMap(info);
  }

  // Presentation & export
  void setExportResolution(String resolution) {
    _exportResolution = resolution;
    notifyListeners();
  }

  void setExportDuration(int seconds) {
    _exportDuration = seconds;
    notifyListeners();
  }

  void onExportProgress(double progress) {
    _exportProgress = progress;
    notifyListeners();
  }

  void onExportCooling(bool cooling) {
    _exportCooling = cooling;
    notifyListeners();
  }

  void onPresentationChanged(bool active) {
    _presentationMode = active;
    notifyListeners();
  }

  Future<void> capturePhoto() async {
    try {
      final res = await _gateway.capturePhoto();
      final path = res?['path']?.toString();
      if (path != null) onMessage?.call('Rasm saqlandi: $path');
    } on ViewerOperationException catch (e) {
      onMessage?.call('Rasm saqlanmadi: ${e.message}');
    }
  }

  Future<void> exportVideo() async {
    final attachedViewId = _viewId;
    if (attachedViewId == null || _exportingVideo) return;
    _exportingVideo = true;
    _exportCooling = false;
    _exportProgress = 0.0;
    notifyListeners();
    try {
      final res = await _gateway.exportVideo(
        resolution: _exportResolution,
        durationSeconds: _exportDuration,
      );
      if (isDisposed || attachedViewId != _viewId) return;
      final path = res?['path']?.toString();
      final w = res?['width'];
      final h = res?['height'];
      if (path != null) {
        onMessage?.call('Video (${w}x$h) saqlandi: $path');
      }
    } on ViewerOperationException catch (e) {
      if (!isDisposed &&
          attachedViewId == _viewId &&
          e.message != 'Bekor qilindi') {
        onMessage?.call('Video xatosi: ${e.message}');
      }
    } finally {
      if (!isDisposed && attachedViewId == _viewId) {
        _exportingVideo = false;
        _exportCooling = false;
        _exportProgress = 0.0;
        notifyListeners();
      }
    }
  }

  Future<void> cancelExport() => _gateway.cancelExport();

  Future<void> togglePresentation() async {
    if (_viewId == null) return;
    final active = await _gateway.setPresentation(!_presentationMode);
    if (isDisposed || active == null) return;
    _presentationMode = active;
    if (_presentationMode) {
      _inspector = null;
      if (_moveDragMode) unawaited(setMoveDragMode(false));
    }
    notifyListeners();
  }

  void _cancelLightingTimer() {
    _lightingPreviewTimer?.cancel();
    _lightingPreviewTimer = null;
    _lightingPreviewActive = false;
    _lightingPending = false;
    _lightingPendingRebake = false;
  }

  @override
  void dispose() {
    _cancelLightingTimer();
    _materialPreviewTimer?.cancel();
    _materialPreviewTimer = null;
    _materialDragListeners.clear();
    _gateway.dispose();
    super.dispose();
  }
}
