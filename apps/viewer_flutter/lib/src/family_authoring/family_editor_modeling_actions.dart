part of 'family_editor_v5_page.dart';

extension _FamilyEditorModelingActions on _FamilyEditorV5PageState {
  void _beginOperation(_Tool tool) {
    if (_tool != _Tool.select) _cancelTool();
    _operationBaseDocument = _document;
    _operationBaseDirty = _dirty;
    _draftFeatureId = null;
    _status = null;

    switch (tool) {
      case _Tool.sketch:
        _enterSketch();
        return;
      case _Tool.extrude:
        _prepareExtrude();
        break;
      case _Tool.revolve:
        _prepareRevolve();
        break;
      case _Tool.move:
      case _Tool.rotate:
      case _Tool.scale:
        _prepareTransform(tool);
        break;
      case _Tool.union:
      case _Tool.subtract:
        _prepareBoolean(tool);
        break;
      case _Tool.select:
        break;
    }
    _rebuildFamilyEditor(() {
      _tool = tool;
      _invalidatePreview();
    });
  }

  void _cancelTool() {
    final base = _operationBaseDocument;
    _rebuildFamilyEditor(() {
      if (_tool == _Tool.sketch && base != null) {
        _document = base;
        _dirty = _operationBaseDirty;
      }
      _tool = _Tool.select;
      _operationBaseDocument = null;
      _draftFeatureId = null;
      _activeSketchId = null;
      _profileId = null;
      _transformSourceId = null;
      _booleanBaseId = null;
      _booleanToolId = null;
      _gizmoStart = null;
      _scalarGizmoStart = null;
      _status = null;
      _invalidatePreview();
    });
  }

  void _prepareExtrude() {
    final selected = _selectedFeature;
    if (selected?.kind == FamilyFeatureKind.extrude) {
      _draftFeatureId = selected!.id;
      _profileId = selected.parameters['profileId']?.toString();
      _extrudeDepth = '${selected.parameters['depth'] ?? 1.0}';
      return;
    }
    _draftFeatureId =
        'feature-extrude-${DateTime.now().microsecondsSinceEpoch}';
    _profileId = _lastClosedSketchId();
    _extrudeDepth = '1.0';
  }

  void _prepareRevolve() {
    final selected = _selectedFeature;
    if (selected?.kind == FamilyFeatureKind.revolve) {
      _draftFeatureId = selected!.id;
      _profileId = selected.parameters['profileId']?.toString();
      _revolveAngle = '${selected.parameters['angle'] ?? 360}';
      return;
    }
    _draftFeatureId =
        'feature-revolve-${DateTime.now().microsecondsSinceEpoch}';
    _profileId = _lastClosedSketchId();
    _revolveAngle = '360';
  }

  void _prepareTransform(_Tool tool) {
    final selected = _selectedFeature;
    if (selected?.kind == FamilyFeatureKind.transform) {
      _draftFeatureId = selected!.id;
      _transformSourceId =
          selected.inputs.isEmpty ? null : selected.inputs.first;
      _tx = '${selected.parameters['translationX'] ?? 0}';
      _ty = '${selected.parameters['translationY'] ?? 0}';
      _tz = '${selected.parameters['translationZ'] ?? 0}';
      _rotation = '${selected.parameters['rotationZ'] ?? 0}';
      _scale = '${selected.parameters['scale'] ?? 1}';
      return;
    }
    _draftFeatureId =
        'feature-transform-${DateTime.now().microsecondsSinceEpoch}';
    _transformSourceId =
        selected != null && _isSolid(selected.kind) ? selected.id : null;
    _tx = '0';
    _ty = '0';
    _tz = '0';
    _rotation = '0';
    _scale = '1';
    if (_transformSourceId == null) {
      _status = 'Tap the solid you want to ${_toolVerb(tool)}.';
    }
  }

  void _prepareBoolean(_Tool tool) {
    final expected = tool == _Tool.union
        ? FamilyFeatureKind.booleanUnion
        : FamilyFeatureKind.booleanSubtract;
    final selected = _selectedFeature;
    if (selected?.kind == expected) {
      _draftFeatureId = selected!.id;
      _booleanBaseId = selected.inputs.isEmpty ? null : selected.inputs.first;
      _booleanToolId = selected.inputs.length > 1 ? selected.inputs[1] : null;
      return;
    }
    _draftFeatureId =
        'feature-boolean-${DateTime.now().microsecondsSinceEpoch}';
    _booleanBaseId =
        selected != null && _isSolid(selected.kind) ? selected.id : null;
    _booleanToolId = null;
    _status = _booleanBaseId == null
        ? '1/2 · Tap the Base solid.'
        : '2/2 · Tap the Tool solid.';
  }

  FamilyDocument get _previewDocument {
    switch (_tool) {
      case _Tool.extrude:
        final profile = _profileId;
        if (profile == null || _extrudeDepth.trim().isEmpty) return _document;
        return _withDraftFeature(
          FamilyFeature(
            id: _draftFeatureId!,
            kind: FamilyFeatureKind.extrude,
            label: _editingLabel(FamilyFeatureKind.extrude, 'Extrude'),
            inputs: <String>[profile],
            parameters: <String, Object?>{
              'profileId': profile,
              'depth': _extrudeDepth.trim(),
            },
          ),
        );
      case _Tool.revolve:
        final profile = _profileId;
        if (profile == null || _revolveAngle.trim().isEmpty) return _document;
        return _withDraftFeature(
          FamilyFeature(
            id: _draftFeatureId!,
            kind: FamilyFeatureKind.revolve,
            label: _editingLabel(FamilyFeatureKind.revolve, 'Revolve'),
            inputs: <String>[profile],
            parameters: <String, Object?>{
              'profileId': profile,
              'angle': _revolveAngle.trim(),
            },
          ),
        );
      case _Tool.move:
      case _Tool.rotate:
      case _Tool.scale:
        final source = _transformSourceId;
        if (source == null) return _document;
        return _withDraftFeature(
          FamilyFeature(
            id: _draftFeatureId!,
            kind: FamilyFeatureKind.transform,
            label: _editingLabel(FamilyFeatureKind.transform, 'Transform'),
            inputs: <String>[source],
            parameters: <String, Object?>{
              'translationX': _tx,
              'translationY': _ty,
              'translationZ': _tz,
              'rotationZ': _rotation,
              'scale': _scale,
            },
          ),
        );
      case _Tool.union:
      case _Tool.subtract:
        final base = _booleanBaseId;
        final tool = _booleanToolId;
        if (base == null || tool == null || base == tool) return _document;
        final kind = _tool == _Tool.union
            ? FamilyFeatureKind.booleanUnion
            : FamilyFeatureKind.booleanSubtract;
        return _withDraftFeature(
          FamilyFeature(
            id: _draftFeatureId!,
            kind: kind,
            label: _editingLabel(
              kind,
              kind == FamilyFeatureKind.booleanUnion ? 'Union' : 'Subtract',
            ),
            inputs: <String>[base, tool],
            parameters: <String, Object?>{'operation': kind.name},
          ),
        );
      case _Tool.select:
      case _Tool.sketch:
        return _document;
    }
  }

  String _editingLabel(FamilyFeatureKind kind, String fallback) {
    final current = _featureById(_draftFeatureId);
    if (current?.kind == kind && current!.label.trim().isNotEmpty) {
      return current.label;
    }
    return fallback;
  }

  FamilyDocument _withDraftFeature(FamilyFeature feature) {
    final index =
        _document.features.indexWhere((item) => item.id == feature.id);
    if (index < 0) {
      return _document.copyWith(
        features: <FamilyFeature>[..._document.features, feature],
      );
    }
    return _document.copyWith(
      features: <FamilyFeature>[
        for (final current in _document.features)
          current.id == feature.id ? feature : current,
      ],
    );
  }
}
