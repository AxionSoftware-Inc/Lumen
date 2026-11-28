import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../domain/view/view_configuration.dart';
import 'opened_view_tab.dart';

typedef ActiveWorkspaceViewChanged = void Function(OpenedViewTab? tab);

/// Owns opened-view tabs, per-view display metadata, and sheet scene caches.
///
/// Geometry remains outside this store. Active-view synchronization is emitted
/// exactly when state changes, so presentation widgets never mutate runtime
/// state while building.
class ViewWorkspaceStore {
  ViewWorkspaceStore.standard({
    ActiveWorkspaceViewChanged? onActiveViewChanged,
  })  : _onActiveViewChanged = onActiveViewChanged,
        _tabs = <OpenedViewTab>[],
        _activeTabId = null;

  final ActiveWorkspaceViewChanged? _onActiveViewChanged;
  final List<OpenedViewTab> _tabs;
  final List<OpenedViewTab> _cameraViews = <OpenedViewTab>[];
  final Map<String, OpenedViewTab> _savedPresentations =
      <String, OpenedViewTab>{};
  final Map<String, RenderScene> _sheetScenes = <String, RenderScene>{};
  String? _activeTabId;
  RenderScene? _sheetSourceScene;

  /// Starts a scene with one view. A project may still open more views from
  /// Project Browser, but project entry should not create a plan and 3D tab
  /// pair that the user did not request.
  void resetForScene(RenderScene scene, {OpenedViewTab? preferredView}) {
    final firstLevel = scene.levels.isEmpty ? null : scene.levels.first;
    final planId = firstLevel == null ? null : floorPlanId(firstLevel.levelId);
    final fallback = firstLevel == null
        ? OpenedViewTab(
            id: threeDViewId,
            label: '3D View',
            kind: OpenedViewKind.threeD,
            projectionMode: RenderSceneProjectionMode.isometric,
          )
        : OpenedViewTab(
            id: planId!,
            label: '${firstLevel.name} plan',
            kind: OpenedViewKind.floorPlan,
            projectionMode: RenderSceneProjectionMode.topDown,
            levelId: firstLevel.levelId,
          );
    final initialView = _viewForScene(scene, preferredView) ?? fallback;
    _tabs
      ..clear()
      ..add(initialView);
    _cameraViews.clear();
    _savedPresentations.clear();
    _sheetSourceScene = null;
    _sheetScenes.clear();
    _activeTabId = initialView.id;
    _notifyActiveViewChanged();
  }

  OpenedViewTab? _viewForScene(
    RenderScene scene,
    OpenedViewTab? preferredView,
  ) {
    if (preferredView == null) return null;
    switch (preferredView.kind) {
      case OpenedViewKind.threeD:
        return OpenedViewTab(
          id: threeDViewId,
          label: '3D View',
          kind: OpenedViewKind.threeD,
          projectionMode: RenderSceneProjectionMode.isometric,
          displayStyle: preferredView.displayStyle,
          orbitProjectionStyle: preferredView.orbitProjectionStyle,
        );
      case OpenedViewKind.floorPlan:
        final levelId = preferredView.levelId;
        final level = levelId == null ? null : scene.levelById(levelId);
        if (level == null) return null;
        return OpenedViewTab(
          id: floorPlanId(level.levelId),
          label: '${level.name} plan',
          kind: OpenedViewKind.floorPlan,
          projectionMode: RenderSceneProjectionMode.topDown,
          levelId: level.levelId,
          displayStyle: preferredView.displayStyle,
          orbitProjectionStyle: preferredView.orbitProjectionStyle,
        );
      case OpenedViewKind.elevation:
        final projection = preferredView.projectionMode;
        if (projection == null ||
            projection == RenderSceneProjectionMode.topDown ||
            projection == RenderSceneProjectionMode.isometric) {
          return null;
        }
        return OpenedViewTab(
          id: preferredView.id,
          label: preferredView.label,
          kind: OpenedViewKind.elevation,
          projectionMode: projection,
          displayStyle: preferredView.displayStyle,
          orbitProjectionStyle: preferredView.orbitProjectionStyle,
        );
      case OpenedViewKind.section:
      case OpenedViewKind.sheet:
      case OpenedViewKind.schedule:
        // These views need project-owned descriptors/records and cannot be
        // reconstructed from a lightweight start-screen preference alone.
        return null;
    }
  }

  static const String threeDViewId = 'view-3d-default';
  static String floorPlanId(int levelId) => 'floor-plan-$levelId';

  List<OpenedViewTab> get tabs => List<OpenedViewTab>.unmodifiable(_tabs);
  List<OpenedViewTab> get cameraViews =>
      List<OpenedViewTab>.unmodifiable(_cameraViews);
  String? get activeTabId => _activeTabId;
  Map<String, OpenedViewTab> get savedPresentations =>
      Map<String, OpenedViewTab>.unmodifiable(_savedPresentations);
  Map<String, RenderScene> get sheetScenes =>
      Map<String, RenderScene>.unmodifiable(_sheetScenes);
  RenderScene? get sheetSourceScene => _sheetSourceScene;

  OpenedViewTab? tabById(String id) {
    for (final tab in _tabs) {
      if (tab.id == id) return tab;
    }
    return null;
  }

  OpenedViewTab? cameraById(String id) {
    for (final cam in _cameraViews) {
      if (cam.id == id) return cam;
    }
    return null;
  }

  void registerCameraView(OpenedViewTab tab) {
    if (!tab.isCameraView) return;
    final index = _cameraViews.indexWhere((item) => item.id == tab.id);
    if (index >= 0) {
      _cameraViews[index] = tab;
    } else {
      _cameraViews.add(tab);
    }
  }

  bool removeCameraView(String id) {
    final index = _cameraViews.indexWhere((item) => item.id == id);
    if (index < 0) return false;
    _cameraViews.removeAt(index);
    return true;
  }

  bool renameCameraView(String id, String newLabel) {
    final trimmed = newLabel.trim();
    if (trimmed.isEmpty) return false;
    final camIndex = _cameraViews.indexWhere((item) => item.id == id);
    if (camIndex < 0) return false;
    final updatedCam = _cameraViews[camIndex].copyWith(label: trimmed);
    _cameraViews[camIndex] = updatedCam;
    final tabIndex = _tabs.indexWhere((item) => item.id == id);
    if (tabIndex >= 0) {
      _tabs[tabIndex] = _tabs[tabIndex].copyWith(label: trimmed);
    }
    return true;
  }

  OpenedViewTab? get activeTab {
    final id = _activeTabId;
    return id == null ? null : tabById(id);
  }

  OpenedViewTab withSavedPresentation(OpenedViewTab tab) {
    final saved = _savedPresentations[tab.id];
    if (saved == null) return tab;
    return tab.copyWith(
      displayStyle: saved.displayStyle,
      orbitProjectionStyle: saved.orbitProjectionStyle,
      scaleDenominator: saved.scaleDenominator,
    );
  }

  bool addTab(OpenedViewTab tab) {
    if (tabById(tab.id) != null) return false;
    _tabs.add(tab);
    if (tab.isCameraView) {
      registerCameraView(tab);
    }
    return true;
  }

  bool replaceTab(OpenedViewTab tab) {
    final index = _tabs.indexWhere((item) => item.id == tab.id);
    if (index < 0) return false;
    _tabs[index] = tab;
    if (tab.isCameraView) {
      registerCameraView(tab);
    }
    return true;
  }

  bool removeTab(String id) {
    final index = _tabs.indexWhere((item) => item.id == id);
    if (index < 0) return false;
    _tabs.removeAt(index);
    _savedPresentations.remove(id);
    if (_activeTabId == id) {
      _activeTabId = _tabs.isEmpty ? null : _tabs.first.id;
      _notifyActiveViewChanged();
    }
    return true;
  }

  void setActiveTab(String? id) {
    if (id != null && tabById(id) == null) return;
    if (_activeTabId == id) return;
    _activeTabId = id;
    _notifyActiveViewChanged();
  }

  bool savePresentation(
    String viewId, {
    RenderSceneDisplayStyle? displayStyle,
    RenderSceneOrbitProjectionStyle? orbitProjectionStyle,
  }) {
    final current = tabById(viewId);
    if (current == null) return false;
    final updated = current.copyWith(
      displayStyle: displayStyle,
      orbitProjectionStyle: orbitProjectionStyle,
    );
    _savedPresentations[viewId] = updated;
    return replaceTab(updated);
  }

  bool updateTabScale(String viewId, int scaleDenominator) {
    final current = tabById(viewId);
    if (current == null) return false;
    final updated = current.copyWith(scaleDenominator: scaleDenominator);
    _savedPresentations[viewId] = updated;
    final replaced = replaceTab(updated);
    if (replaced && viewId == _activeTabId) {
      _notifyActiveViewChanged();
    }
    return replaced;
  }

  void cacheSheetSource(RenderScene? scene) {
    _sheetSourceScene = scene;
  }

  void cacheSheetScene(String viewId, RenderScene scene) {
    _sheetScenes[viewId] = scene;
  }

  void clearSheetCache() {
    _sheetSourceScene = null;
    _sheetScenes.clear();
  }

  void _notifyActiveViewChanged() {
    _onActiveViewChanged?.call(activeTab);
  }
}
