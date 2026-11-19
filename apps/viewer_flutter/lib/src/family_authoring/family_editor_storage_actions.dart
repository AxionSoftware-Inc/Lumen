part of 'family_editor_v5_page.dart';

extension _FamilyEditorStorageActions on _FamilyEditorV5PageState {
  Future<void> _importGltf() async {
    if (_tool != _Tool.select) _cancelTool();
    final unitScale = await FamilyImportUnitsDialog.show(context);
    if (!mounted || unitScale == null) return;
    try {
      final imported = await FamilyMeshImporter.pickGltf(unitScale: unitScale);
      if (!mounted || imported == null) return;
      _undo.add(_document);
      _redo.clear();
      _rebuildFamilyEditor(() {
        _document = imported.document;
        _assetPath = null;
        _selectedTypeId = imported.document.types.first.id;
        _selectedFeatureId = imported.document.features.last.id;
        _nameController.text = imported.document.name;
        _dirty = true;
        _status =
            'Imported ${imported.vertexCount} vertices · ${imported.faceCount} faces.';
        _invalidatePreview();
      });
    } catch (error) {
      if (mounted) _rebuildFamilyEditor(() => _status = 'Import failed: $error');
    }
  }

  Future<void> _addNestedFamily() async {
    if (_tool != _Tool.select) _cancelTool();
    final assets = await FamilyFileStore.listStored();
    if (!mounted) return;
    final feature = await FamilyNestedFeatureDialog.show(
      context,
      parent: _document,
      availableAssets: assets,
    );
    if (!mounted || feature == null) return;
    final candidate = _document.copyWith(
      features: <FamilyFeature>[..._document.features, feature],
    );
    final validation = FamilyDocumentValidator.validate(candidate);
    if (!validation.isValid) {
      _rebuildFamilyEditor(() => _status = validation.errors.first);
      return;
    }
    _selectedFeatureId = feature.id;
    _commitDocument(candidate, status: '${feature.label} added.');
  }

  Future<void> _deleteSelected() async {
    if (_tool != _Tool.select) return;
    final feature = _selectedFeature;
    if (feature == null || _document.features.length <= 1) return;
    final used = _document.features.any(
      (candidate) =>
          candidate.id != feature.id && candidate.inputs.contains(feature.id),
    );
    if (used) {
      _rebuildFamilyEditor(() => _status =
          'This feature is used by a later operation. Edit that operation first.');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Delete ${_featureName(feature)}?'),
        content: const Text(
            'This removes the selected operation from the family history.'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    final candidate = _document.copyWith(
      features: <FamilyFeature>[
        for (final current in _document.features)
          if (current.id != feature.id) current,
      ],
    );
    _selectedFeatureId = _lastSolid(candidate)?.id;
    _commitDocument(candidate, status: 'Feature deleted.');
  }

  void _selectType(String? id) {
    if (id == null) return;
    _rebuildFamilyEditor(() {
      _selectedTypeId = id;
      _invalidatePreview();
    });
  }

  void _updateDimension(String id, String raw) {
    final value = double.tryParse(raw.trim().replaceAll(',', '.'));
    if (value == null || !value.isFinite || value <= 0) {
      _rebuildFamilyEditor(() => _status = '$id must be a positive number.');
      return;
    }
    FamilyParameterDefinition? parameter;
    for (final item in _document.parameters) {
      if (item.id == id) {
        parameter = item;
        break;
      }
    }
    if (parameter == null || parameter.hasFormula) return;
    final selected = _selectedType;
    final replacement = selected.copyWith(
      values: <String, Object?>{...selected.values, id: value},
    );
    _commitDocument(
      _document.copyWith(
        types: <FamilyTypeDefinition>[
          for (final type in _document.types)
            type.id == selected.id ? replacement : type,
        ],
      ),
      status: '${parameter.label} updated.',
    );
  }

  void _duplicateType() {
    final source = _selectedType;
    final next = FamilyTypeDefinition(
      id: 'type-${DateTime.now().microsecondsSinceEpoch}',
      name: '${source.name} Copy',
      values: Map<String, Object?>.from(source.values),
    );
    _selectedTypeId = next.id;
    _commitDocument(
      _document
          .copyWith(types: <FamilyTypeDefinition>[..._document.types, next]),
      status: 'Family type duplicated.',
    );
  }

  Future<void> _preflightDependencies(FamilyDocument candidate) async {
    if (!candidate.features.any(
      (feature) => feature.kind == FamilyFeatureKind.nestedFamily,
    )) {
      return;
    }
    final assets = await FamilyFileStore.listStored();
    final available = <FamilyDocument>[
      candidate,
      for (final asset in assets)
        if (asset.document.id != candidate.id) asset.document,
    ];
    for (final type in candidate.types) {
      FamilyDependencyResolver.resolve(
        candidate,
        type,
        availableDocuments: available,
      );
    }
  }

  Future<bool> _save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_tool != _Tool.select) {
      _rebuildFamilyEditor(
          () => _status = 'Finish or cancel the active tool before saving.');
      return false;
    }
    final name = _nameController.text.trim();
    final candidate = name.isEmpty ? _document : _document.copyWith(name: name);
    final validation = FamilyDocumentValidator.validate(candidate);
    if (!validation.isValid) {
      _rebuildFamilyEditor(() => _status = validation.errors.first);
      return false;
    }
    _rebuildFamilyEditor(() => _status = 'Saving…');
    try {
      await _preflightDependencies(candidate);
      final path = _assetPath == null
          ? await FamilyFileStore.save(candidate)
          : await FamilyFileStore.saveAsset(candidate,
              existingPath: _assetPath!);
      if (!mounted || path == null) return false;
      _rebuildFamilyEditor(() {
        _document = candidate;
        _assetPath = path;
        _dirty = false;
        _status = 'Saved.';
      });
      return true;
    } catch (error) {
      if (mounted) _rebuildFamilyEditor(() => _status = 'Save failed: $error');
      return false;
    }
  }

  Future<void> _requestClose() async {
    if (_tool != _Tool.select) {
      _cancelTool();
      return;
    }
    if (!_dirty) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    final action = await showDialog<_CloseAction>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Unsaved family'),
        content: const Text('Save this family before leaving?'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Keep editing'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(_CloseAction.discard),
            child: const Text('Discard'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(_CloseAction.save),
            child: const Text('Save & close'),
          ),
        ],
      ),
    );
    if (!mounted || action == null) return;
    if (action == _CloseAction.save) {
      if (await _save() && mounted) Navigator.of(context).pop();
    } else {
      Navigator.of(context).pop();
    }
  }

}
