// ignore_for_file: invalid_use_of_protected_member

part of 'family_editor_v5_page.dart';

extension _FamilyEditorInspectorPart on _FamilyEditorV5PageState {
  Widget _buildInspector() {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _buildTypeCard(),
            const SizedBox(height: 10),
            switch (_tool) {
              _Tool.select => _buildSelectionInspector(),
              _Tool.sketch => _commandCard(
                  title: 'Sketch',
                  subtitle: 'Project plan viewport',
                  body: const Text(
                      'Use Rectangle/Circle or tap points manually. Pinch/pan works like the project plan, then Finish.'),
                ),
              _Tool.extrude => _buildExtrudeInspector(),
              _Tool.revolve => _buildRevolveInspector(),
              _Tool.move ||
              _Tool.rotate ||
              _Tool.scale =>
                _buildTransformInspector(),
              _Tool.union || _Tool.subtract => _buildBooleanInspector(),
            },
          ],
        ),
      ),
    );
  }

  Widget _buildTypeCard() {
    return _commandCard(
      title: 'Family type',
      subtitle: 'Common dimensions',
      body: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: ValueKey<String>(_selectedType.id),
                  initialValue: _selectedType.id,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Type',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: <DropdownMenuItem<String>>[
                    for (final type in _document.types)
                      DropdownMenuItem<String>(
                        value: type.id,
                        child: Text(
                          type.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: _tool == _Tool.select ? _selectType : null,
                ),
              ),
              const SizedBox(width: 5),
              IconButton.filledTonal(
                tooltip: 'Duplicate type',
                onPressed: _tool == _Tool.select ? _duplicateType : null,
                icon: const Icon(Icons.content_copy_outlined),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Row(
            children: <Widget>[
              Expanded(child: _dimensionField('width')),
              const SizedBox(width: 5),
              Expanded(child: _dimensionField('depth')),
              const SizedBox(width: 5),
              Expanded(child: _dimensionField('height')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _dimensionField(String id) {
    FamilyParameterDefinition? parameter;
    for (final item in _document.parameters) {
      if (item.id == id) parameter = item;
    }
    final value = _selectedType.values[id] ?? parameter?.defaultValue ?? 1.0;
    return TextFormField(
      key: ValueKey<String>('${_selectedType.id}:$id:$value'),
      initialValue: '$value',
      enabled: _tool == _Tool.select && parameter?.hasFormula != true,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: _dimensionLabel(id),
        suffixText: 'm',
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      onFieldSubmitted: (raw) => _updateDimension(id, raw),
    );
  }

  Widget _buildSelectionInspector() {
    final selected = _selectedFeature;
    return _commandCard(
      title: selected == null ? 'Select' : _featureName(selected),
      subtitle: selected == null
          ? 'Tap the model or choose a tool'
          : selected.kind.name,
      body: selected == null
          ? const Text(
              'Create a sketch, or tap the model to edit the latest solid.')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(_featureDescription(selected)),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    if (selected.kind == FamilyFeatureKind.profile)
                      FilledButton.tonal(
                        onPressed: () => _beginOperation(_Tool.sketch),
                        child: const Text('Edit sketch'),
                      ),
                    if (selected.kind == FamilyFeatureKind.extrude)
                      FilledButton.tonal(
                        onPressed: () => _beginOperation(_Tool.extrude),
                        child: const Text('Edit Extrude'),
                      ),
                    if (selected.kind == FamilyFeatureKind.revolve)
                      FilledButton.tonal(
                        onPressed: () => _beginOperation(_Tool.revolve),
                        child: const Text('Edit Revolve'),
                      ),
                    if (_isSolid(selected.kind))
                      OutlinedButton(
                        onPressed: () => _beginOperation(_Tool.move),
                        child: const Text('Move'),
                      ),
                    OutlinedButton.icon(
                      onPressed: _deleteSelected,
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('Delete'),
                    ),
                  ],
                ),
              ],
            ),
    );
  }

  Widget _buildExtrudeInspector() {
    final sketches =
        _document.sketches.where((sketch) => sketch.isValid).toList();
    return _commandCard(
      title: 'Extrude',
      subtitle: 'Drag blue D handle or enter exact Depth',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (sketches.isEmpty)
            FilledButton.icon(
              onPressed: () {
                _cancelTool();
                _beginOperation(_Tool.sketch);
              },
              icon: const Icon(Icons.polyline_outlined),
              label: const Text('Draw profile first'),
            )
          else ...<Widget>[
            DropdownButtonFormField<String>(
              key: ValueKey<String?>(_profileId),
              initialValue: sketches.any((sketch) => sketch.id == _profileId)
                  ? _profileId
                  : sketches.last.id,
              decoration: const InputDecoration(
                labelText: 'Profile',
                border: OutlineInputBorder(),
              ),
              items: <DropdownMenuItem<String>>[
                for (final sketch in sketches)
                  DropdownMenuItem(value: sketch.id, child: Text(sketch.name)),
              ],
              onChanged: (id) => setState(() {
                _profileId = id;
                _invalidatePreview();
              }),
            ),
            const SizedBox(height: 8),
            TextFormField(
              key: ValueKey<String>('extrude:$_extrudeDepth'),
              initialValue: _extrudeDepth,
              decoration: const InputDecoration(
                labelText: 'Depth',
                suffixText: 'm or parameter',
                border: OutlineInputBorder(),
              ),
              onChanged: (value) => setState(() {
                _extrudeDepth = value;
                _invalidatePreview();
              }),
            ),
            if (double.tryParse(_extrudeDepth) != null)
              Slider(
                value: double.parse(_extrudeDepth).clamp(0.01, 10.0).toDouble(),
                min: 0.01,
                max: 10.0,
                onChanged: (value) => setState(() {
                  _extrudeDepth = _format(value);
                  _invalidatePreview();
                }),
              ),
            _applyCancelRow('Apply Extrude'),
          ],
        ],
      ),
    );
  }

  Widget _buildRevolveInspector() {
    final sketches =
        _document.sketches.where((sketch) => sketch.isValid).toList();
    return _commandCard(
      title: 'Revolve',
      subtitle: 'Drag orange ring or enter exact Angle',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (sketches.isEmpty)
            FilledButton.icon(
              onPressed: () {
                _cancelTool();
                _beginOperation(_Tool.sketch);
              },
              icon: const Icon(Icons.polyline_outlined),
              label: const Text('Draw profile first'),
            )
          else ...<Widget>[
            DropdownButtonFormField<String>(
              key: ValueKey<String?>(_profileId),
              initialValue: sketches.any((sketch) => sketch.id == _profileId)
                  ? _profileId
                  : sketches.last.id,
              decoration: const InputDecoration(
                labelText: 'Profile',
                border: OutlineInputBorder(),
              ),
              items: <DropdownMenuItem<String>>[
                for (final sketch in sketches)
                  DropdownMenuItem(value: sketch.id, child: Text(sketch.name)),
              ],
              onChanged: (id) => setState(() {
                _profileId = id;
                _invalidatePreview();
              }),
            ),
            const SizedBox(height: 8),
            TextFormField(
              key: ValueKey<String>('revolve:$_revolveAngle'),
              initialValue: _revolveAngle,
              decoration: const InputDecoration(
                labelText: 'Angle',
                suffixText: '°',
                border: OutlineInputBorder(),
              ),
              onChanged: (value) => setState(() {
                _revolveAngle = value;
                _invalidatePreview();
              }),
            ),
            Slider(
              value: _parse(_revolveAngle, 360).clamp(1.0, 360.0).toDouble(),
              min: 1,
              max: 360,
              onChanged: (value) => setState(() {
                _revolveAngle = _format(value);
                _invalidatePreview();
              }),
            ),
            _applyCancelRow('Apply Revolve'),
          ],
        ],
      ),
    );
  }

  Widget _buildTransformInspector() {
    final source = _featureById(_transformSourceId);
    return _commandCard(
      title: _toolLabel(_tool),
      subtitle: source == null
          ? 'Tap a solid in the viewport'
          : 'Drag the gizmo directly on the model',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (source == null)
            const Text(
                'The viewport is in pick mode. Tap the solid you want to modify.')
          else ...<Widget>[
            Row(
              children: <Widget>[
                const Icon(Icons.check_circle_outline, size: 18),
                const SizedBox(width: 6),
                Expanded(child: Text('Source: ${_featureName(source)}')),
                TextButton(
                  onPressed: () => setState(() {
                    _transformSourceId = null;
                    _invalidatePreview();
                  }),
                  child: const Text('Change'),
                ),
              ],
            ),
            const SizedBox(height: 7),
            if (_tool == _Tool.move)
              Row(
                children: <Widget>[
                  Expanded(child: _numericDraftField('X', _tx, (v) => _tx = v)),
                  const SizedBox(width: 5),
                  Expanded(child: _numericDraftField('Y', _ty, (v) => _ty = v)),
                  const SizedBox(width: 5),
                  Expanded(child: _numericDraftField('Z', _tz, (v) => _tz = v)),
                ],
              ),
            if (_tool == _Tool.rotate)
              _numericDraftField(
                'Rotation · vertical axis °',
                _rotation,
                (v) => _rotation = v,
              ),
            if (_tool == _Tool.scale)
              _numericDraftField('Scale', _scale, (v) => _scale = v),
            const SizedBox(height: 8),
            const Text(
                'Drag the coloured handles in the viewport. Releasing a gizmo commits one undo step.'),
            const SizedBox(height: 8),
            TextButton(
                onPressed: _cancelTool, child: const Text('Done / leave tool')),
          ],
        ],
      ),
    );
  }

  Widget _numericDraftField(
    String label,
    String value,
    ValueChanged<String> assign,
  ) {
    return TextFormField(
      key: ValueKey<String>('$label:$value'),
      initialValue: value,
      keyboardType:
          const TextInputType.numberWithOptions(decimal: true, signed: true),
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      onChanged: (raw) => setState(() {
        assign(raw);
        _invalidatePreview();
      }),
      onFieldSubmitted: (_) => _commitTool(stayInTool: true),
    );
  }

  Widget _buildBooleanInspector() {
    final subtract = _tool == _Tool.subtract;
    final base = _featureById(_booleanBaseId);
    final tool = _featureById(_booleanToolId);
    return _commandCard(
      title: subtract ? 'Subtract' : 'Union',
      subtitle: subtract ? 'Base − Tool' : 'Base + Tool',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _pickStep(
            number: '1',
            label: 'Base',
            feature: base,
            onChange: () => setState(() {
              _booleanBaseId = null;
              _booleanToolId = null;
              _invalidatePreview();
            }),
          ),
          const SizedBox(height: 7),
          _pickStep(
            number: '2',
            label: 'Tool',
            feature: tool,
            onChange: () => setState(() {
              _booleanToolId = null;
              _invalidatePreview();
            }),
          ),
          const SizedBox(height: 10),
          if (base != null && tool != null)
            _applyCancelRow(subtract ? 'Apply Subtract' : 'Apply Union')
          else
            OutlinedButton(
              onPressed: _cancelTool,
              child: const Text('Cancel'),
            ),
        ],
      ),
    );
  }

  Widget _pickStep({
    required String number,
    required String label,
    required FamilyFeature? feature,
    required VoidCallback onChange,
  }) {
    return Container(
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        children: <Widget>[
          CircleAvatar(radius: 13, child: Text(number)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              feature == null
                  ? '$label · tap in viewport'
                  : '$label · ${_featureName(feature)}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          if (feature != null)
            TextButton(onPressed: onChange, child: const Text('Change')),
        ],
      ),
    );
  }

  Widget _applyCancelRow(String applyLabel) {
    return Row(
      children: <Widget>[
        Expanded(
          child: OutlinedButton(
            onPressed: _cancelTool,
            child: const Text('Cancel'),
          ),
        ),
        const SizedBox(width: 7),
        Expanded(
          flex: 2,
          child: FilledButton.icon(
            onPressed: _commitTool,
            icon: const Icon(Icons.check),
            label: Text(applyLabel),
          ),
        ),
      ],
    );
  }

  Widget _commandCard({
    required String title,
    required String subtitle,
    required Widget body,
  }) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(title,
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 10),
            body,
          ],
        ),
      ),
    );
  }

  double _typeNumber(String id, double fallback) {
    final raw = _selectedType.values[id];
    if (raw is num) return raw.toDouble();
    return double.tryParse('$raw') ?? fallback;
  }
}

