part of 'render_scene_viewport_controller.dart';

extension _RenderSceneViewportSelection on RenderSceneViewportController {
  Future<void> _selectElement(String? elementId) async {
    await selectElements(
      elementId == null ? <String>{} : <String>{elementId},
      activeElementId: elementId,
    );
  }

  Future<void> _selectElements(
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
    _notifyViewportListeners();
    await _invokeLatest('setSelection', <String, Object?>{
      'ids': normalized.toList(),
      'activeId': resolvedActive,
    });
    setSelectionRectangle(null);
  }

  Future<void> _selectLevel(int? levelId) async {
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
    _notifyViewportListeners();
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

  Future<void> _highlightElement(String? elementId) async {
    if (_highlightedElementId == elementId) {
      return;
    }

    _highlightedElementId = elementId;
    _notifyViewportListeners();
    await _invokeLatest('highlightElement', elementId);
  }

  /// Delegates a 3D tap to Filament after keeping its coordinates independent
  /// of Android's physical-pixel and rotation transforms.
  Future<void> _pickNativeAt(Offset localPosition, Size viewportSize) async {
    if (_projectionMode.is3D == false || viewportSize.isEmpty) {
      return;
    }
    await _invoke('pickNormalized', <String, double>{
      'x': (localPosition.dx / viewportSize.width).clamp(0.0, 1.0),
      'y': (localPosition.dy / viewportSize.height).clamp(0.0, 1.0),
    });
  }
}
