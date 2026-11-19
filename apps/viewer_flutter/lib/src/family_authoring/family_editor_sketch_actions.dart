part of 'family_editor_v5_page.dart';

extension _FamilyEditorSketchActions on _FamilyEditorV5PageState {
  void _enterSketch() {
    final selected = _selectedFeature;
    String? sketchId;
    if (selected?.kind == FamilyFeatureKind.profile) {
      sketchId = selected!.parameters['profileId']?.toString();
    }
    if (sketchId != null &&
        _document.sketches.any((sketch) => sketch.id == sketchId)) {
      _rebuildFamilyEditor(() {
        _tool = _Tool.sketch;
        _activeSketchId = sketchId;
        _status = 'Sketch · tap empty space to draw; drag a point to reshape.';
      });
      return;
    }

    final stamp = DateTime.now().microsecondsSinceEpoch;
    final sketch = FamilySketch(
      id: 'sketch-$stamp',
      name: 'Profile ${_document.sketches.length + 1}',
      plane: FamilySketchPlane.xy,
    );
    final feature = FamilyFeature(
      id: 'feature-profile-$stamp',
      kind: FamilyFeatureKind.profile,
      label: sketch.name,
      inputs: <String>[sketch.id],
      parameters: <String, Object?>{'profileId': sketch.id},
    );
    _rebuildFamilyEditor(() {
      _tool = _Tool.sketch;
      _activeSketchId = sketch.id;
      _selectedFeatureId = feature.id;
      _document = _document.copyWith(
        sketches: <FamilySketch>[..._document.sketches, sketch],
        features: <FamilyFeature>[..._document.features, feature],
      );
      _dirty = true;
      _status = 'Sketch · draw points or choose Rectangle/Circle.';
      _invalidatePreview();
    });
  }

  void _updateSketch(FamilySketch next) {
    _rebuildFamilyEditor(() {
      _document = _document.copyWith(
        sketches: <FamilySketch>[
          for (final sketch in _document.sketches)
            sketch.id == next.id ? next : sketch,
        ],
      );
      _dirty = true;
      _invalidatePreview();
    });
  }

  void _addSketchPoint(FamilySketchPoint point) {
    final sketch = _activeSketch;
    if (sketch == null || sketch.closed) return;
    final index = sketch.points.length;
    _updateSketch(
      sketch.copyWith(
        points: <FamilySketchPoint>[
          ...sketch.points,
          point.copyWith(id: '${sketch.id}:point-$index'),
        ],
      ),
    );
  }

  void _moveSketchPoint(int index, FamilySketchPoint point) {
    final sketch = _activeSketch;
    if (sketch == null || index < 0 || index >= sketch.points.length) return;
    final points = <FamilySketchPoint>[...sketch.points];
    points[index] = point.copyWith(id: points[index].id);
    _updateSketch(sketch.copyWith(points: points));
  }

  void _rectangleSketch() {
    final sketch = _activeSketch;
    if (sketch == null) return;
    final width = _typeNumber('width', 1);
    final height = _typeNumber('height', 1);
    final hw = math.max(0.05, width * 0.5);
    final hh = math.max(0.05, height * 0.5);
    _updateSketch(
      sketch.copyWith(
        points: <FamilySketchPoint>[
          FamilySketchPoint(id: '${sketch.id}:point-0', x: -hw, y: -hh),
          FamilySketchPoint(id: '${sketch.id}:point-1', x: hw, y: -hh),
          FamilySketchPoint(id: '${sketch.id}:point-2', x: hw, y: hh),
          FamilySketchPoint(id: '${sketch.id}:point-3', x: -hw, y: hh),
        ],
        closed: true,
      ),
    );
  }

  void _circleSketch() {
    final sketch = _activeSketch;
    if (sketch == null) return;
    final radius = math.max(
      0.05,
      math.min(_typeNumber('width', 1), _typeNumber('height', 1)) * 0.5,
    );
    const segments = 24;
    _updateSketch(
      sketch.copyWith(
        points: <FamilySketchPoint>[
          for (var index = 0; index < segments; index++)
            FamilySketchPoint(
              id: '${sketch.id}:point-$index',
              x: math.cos(index / segments * math.pi * 2) * radius,
              y: math.sin(index / segments * math.pi * 2) * radius,
            ),
        ],
        closed: true,
      ),
    );
  }

  void _toggleSketchClosed() {
    final sketch = _activeSketch;
    if (sketch == null) return;
    if (!sketch.closed && sketch.points.length < 3) {
      _rebuildFamilyEditor(() => _status = 'A closed profile needs at least 3 points.');
      return;
    }
    _updateSketch(sketch.copyWith(closed: !sketch.closed));
  }

  void _finishSketch() {
    final sketch = _activeSketch;
    if (sketch == null || !sketch.isValid) {
      _rebuildFamilyEditor(() => _status = 'Close the profile before finishing.');
      return;
    }
    final base = _operationBaseDocument;
    if (base != null && base.toJsonText() != _document.toJsonText()) {
      _undo.add(base);
      _redo.clear();
    }
    _rebuildFamilyEditor(() {
      _tool = _Tool.select;
      _profileId = sketch.id;
      _activeSketchId = null;
      _operationBaseDocument = null;
      _status = 'Profile ready · choose Extrude or Revolve.';
    });
  }

  String? _lastClosedSketchId() {
    for (var index = _document.sketches.length - 1; index >= 0; index--) {
      if (_document.sketches[index].isValid) {
        return _document.sketches[index].id;
      }
    }
    return null;
  }

  List<FamilyFeature> _eligibleSolids() {
    final draftId = _draftFeatureId;
    final draftIndex = draftId == null
        ? -1
        : _document.features.indexWhere((feature) => feature.id == draftId);
    final limit = draftIndex >= 0 ? draftIndex : _document.features.length;
    return <FamilyFeature>[
      for (var index = 0; index < limit; index++)
        if (_isSolid(_document.features[index].kind)) _document.features[index],
    ];
  }

}
