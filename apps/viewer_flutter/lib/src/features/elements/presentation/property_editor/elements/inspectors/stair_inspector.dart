part of '../../property_editor.dart';

Widget _buildStairInspector(_ObjectInspectorContext context) =>
    _StairPropertiesSection(
      object: context.object,
      scene: context.scene,
      units: context.units,
      commands: context.commands,
      onApplied: context.onApplied,
    );

class _StairPropertiesSection extends StatefulWidget {
  const _StairPropertiesSection({
    required this.object,
    required this.scene,
    required this.units,
    required this.commands,
    required this.onApplied,
  });

  final RenderSceneObject object;
  final RenderScene scene;
  final ProjectUnitSettings units;
  final AuthoringCommandService commands;
  final ApplyInspectorResult onApplied;

  @override
  State<_StairPropertiesSection> createState() =>
      _StairPropertiesSectionState();
}

class _StairPropertiesSectionState extends State<_StairPropertiesSection> {
  late TextEditingController _width;
  late TextEditingController _runLength;
  late TextEditingController _landing;
  late int _layoutKind;
  late bool _railingEnabled;
  late int _assemblyId;
  late List<RenderScenePoint> _pathPoints;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _readParameters();
  }

  @override
  void didUpdateWidget(covariant _StairPropertiesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.object.elementId != widget.object.elementId ||
        oldWidget.object.revision != widget.object.revision ||
        oldWidget.units != widget.units) {
      _restoreFromObject();
    }
  }

  void _readParameters() {
    final parameters = StairElementParameters.fromObject(widget.object);
    _width = TextEditingController(
      text: widget.units.formatLength(
        parameters.widthMeters ?? 1.2,
        withUnit: false,
      ),
    );
    _runLength = TextEditingController(
      text: widget.units.formatLength(
        parameters.totalRunMeters ?? 2.8,
        withUnit: false,
      ),
    );
    _landing = TextEditingController(
      text: widget.units.formatLength(
        parameters.landingDepthMeters,
        withUnit: false,
      ),
    );
    _layoutKind = parameters.layoutKind;
    _railingEnabled = parameters.railingEnabled;
    _assemblyId = parameters.assemblyId;
    _pathPoints = parameters.pathPoints;
  }

  void _restoreFromObject() {
    final parameters = StairElementParameters.fromObject(widget.object);
    _width.text = widget.units.formatLength(
      parameters.widthMeters ?? 1.2,
      withUnit: false,
    );
    _runLength.text = widget.units.formatLength(
      parameters.totalRunMeters ?? 2.8,
      withUnit: false,
    );
    _landing.text = widget.units.formatLength(
      parameters.landingDepthMeters,
      withUnit: false,
    );
    void apply() {
      _layoutKind = parameters.layoutKind;
      _railingEnabled = parameters.railingEnabled;
      _assemblyId = parameters.assemblyId;
      _pathPoints = parameters.pathPoints;
    }

    if (mounted) {
      setState(apply);
    } else {
      apply();
    }
  }

  @override
  void dispose() {
    _width.dispose();
    _runLength.dispose();
    _landing.dispose();
    super.dispose();
  }

  double? _length(String value) {
    final display = double.tryParse(value.trim());
    if (display == null || !display.isFinite) return null;
    return widget.units.toMeters(display);
  }

  String _layoutLabel(int kind) => switch (kind) {
        1 => 'L-shaped',
        2 => 'U-shaped',
        3 => 'Custom path',
        _ => 'Straight',
      };

  Future<void> _selectAssembly(int? newAssemblyId) async {
    final stairId = widget.object.elementId;
    if (newAssemblyId == null ||
        newAssemblyId == _assemblyId ||
        stairId == null ||
        _busy) {
      return;
    }
    final previousAssemblyId = _assemblyId;
    setState(() {
      _busy = true;
      _assemblyId = newAssemblyId;
    });
    try {
      final selected = widget.scene.stairTypes
          .where((t) => t.id == newAssemblyId)
          .firstOrNull;
      final result = await widget.commands.setElementAssembly(
        elementId: stairId,
        assemblyId: newAssemblyId,
      );
      if (result.scene == null) {
        if (mounted) setState(() => _assemblyId = previousAssemblyId);
        return;
      }
      await widget.onApplied(
        result,
        selected == null
            ? 'Stair type applied.'
            : '${selected.name} applied.',
      );
    } catch (_) {
      if (mounted) setState(() => _assemblyId = previousAssemblyId);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save({List<RenderScenePoint>? overridePathPoints}) async {
    final stairId = widget.object.elementId;
    final width = _length(_width.text);
    final runLength = _length(_runLength.text);
    final landing = _length(_landing.text);
    var nextPath = overridePathPoints ?? _pathPoints;
    if (overridePathPoints == null &&
        runLength != null &&
        runLength >= 0.5 &&
        nextPath.length >= 2) {
      nextPath = StairAuthoringGeometry.scalePathToLength(nextPath, runLength);
    }
    final minimumPathPoints = switch (_layoutKind) {
      0 => 0,
      1 => 3,
      2 => 4,
      _ => 2,
    };
    if (_busy ||
        stairId == null ||
        width == null ||
        width <= 0.0 ||
        landing == null ||
        landing < 0.0 ||
        (nextPath.isNotEmpty && nextPath.length < minimumPathPoints) ||
        (nextPath.isEmpty && _layoutKind != 0)) {
      _restoreFromObject();
      return;
    }
    setState(() => _busy = true);
    try {
      final result = await widget.commands.updateStairLayout(
        stairId: stairId,
        pathPoints: nextPath,
        widthMeters: width,
        landingDepthMeters: landing,
        layoutKind: _layoutKind,
        railingEnabled: _railingEnabled,
      );
      if (result.scene == null) {
        _restoreFromObject();
        return;
      }
      await widget.onApplied(result, 'Stair properties updated.');
    } catch (_) {
      _restoreFromObject();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _selectLayout(int? value) {
    if (value == null || _busy) return;
    final requiredPoints = switch (value) {
      0 => 2,
      1 => 3,
      2 => 4,
      _ => 2,
    };
    if (_pathPoints.isNotEmpty && _pathPoints.length < requiredPoints) return;
    if (_pathPoints.isEmpty && value != 0) return;
    setState(() => _layoutKind = value);
    unawaited(_save());
  }

  void _reverseDirection() {
    if (_busy || _pathPoints.length < 2) return;
    final reversed = _pathPoints.reversed.toList(growable: false);
    setState(() => _pathPoints = reversed);
    unawaited(_save(overridePathPoints: reversed));
  }

  @override
  Widget build(BuildContext context) {
    final parameters = StairElementParameters.fromObject(widget.object);
    final hasEditablePath = _pathPoints.isNotEmpty;
    final baseLevel = widget.scene.levelById(parameters.baseLevelId)?.name ??
        (parameters.baseLevelId != null ? 'Qavat ${parameters.baseLevelId}' : '-');
    final topLevel = widget.scene.levelById(parameters.topLevelId)?.name ??
        (parameters.topLevelId != null ? 'Qavat ${parameters.topLevelId}' : '-');

    return _InspectorCard(
      title: 'Zina sozlamalari',
      icon: _icon(widget.object.kindKey),
      children: <Widget>[
        if (widget.scene.stairTypes.isNotEmpty) ...<Widget>[
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<int>(
              segments: <ButtonSegment<int>>[
                for (final stairType in widget.scene.stairTypes)
                  ButtonSegment<int>(
                    value: stairType.id,
                    icon: Icon(
                      stairType.name.contains('Assembled')
                          ? Icons.stairs_outlined
                          : Icons.architecture_outlined,
                      size: 16,
                    ),
                    label: Text(
                      stairType.name.contains('Assembled')
                          ? "Yig'ma me'moriy"
                          : "Monolit beton",
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              selected: <int>{
                widget.scene.stairTypes.any((t) => t.id == _assemblyId)
                    ? _assemblyId
                    : widget.scene.stairTypes.first.id,
              },
              onSelectionChanged: _busy
                  ? null
                  : (values) {
                      if (values.isNotEmpty) {
                        unawaited(_selectAssembly(values.first));
                      }
                    },
            ),
          ),
          const SizedBox(height: 8),
        ],
        _row('Asosiy qavat (Base)', baseLevel),
        _row('Yuqori qavat (Top)', topLevel),
        if (parameters.riserCount != null)
          _row("Pog'onalar soni", '${parameters.riserCount} ta'),
        if (parameters.totalRiseMeters != null)
          _row(
            'Umumiy balandlik',
            widget.units.formatLength(parameters.totalRiseMeters!),
          ),
        if (parameters.totalRunMeters != null)
          _row(
            'Marsh uzunligi',
            widget.units.formatLength(parameters.totalRunMeters!),
          ),
        _fieldPair(
          'Kengligi (${widget.units.lengthSymbol})',
          _width,
          'Uzunligi (${widget.units.lengthSymbol})',
          _runLength,
          numeric: true,
          onEditingComplete: _save,
        ),
        _field(
          'Maydoncha (${widget.units.lengthSymbol})',
          _landing,
          numeric: true,
          onEditingComplete: _save,
        ),
        const SizedBox(height: 6),
        Row(
          children: <Widget>[
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: _busy ? null : _save,
                icon: const Icon(Icons.check_rounded, size: 18),
                label: const Text("O'lchamlarni qo'llash"),
              ),
            ),
            if (_pathPoints.length >= 2) ...<Widget>[
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: "Yo'nalishni teskari qilish",
                onPressed: _busy ? null : _reverseDirection,
                icon: const Icon(Icons.swap_vert_rounded, size: 20),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<int>(
          isExpanded: true,
          initialValue: _layoutKind,
          decoration: _dropdownDecoration('Shakli (Layout)'),
          items: <DropdownMenuItem<int>>[
            if (!hasEditablePath || _pathPoints.length == 2)
              const DropdownMenuItem(value: 0, child: Text('To‘g‘ri (Straight)')),
            if (!hasEditablePath || _pathPoints.length >= 3)
              const DropdownMenuItem(value: 1, child: Text('G-simon (L-shaped)')),
            if (!hasEditablePath || _pathPoints.length >= 4)
              const DropdownMenuItem(value: 2, child: Text('P-simon (U-shaped)')),
            if (hasEditablePath && _pathPoints.length >= 2)
              const DropdownMenuItem(value: 3, child: Text('Ixtiyoriy (Custom)')),
          ],
          onChanged: _selectLayout,
        ),
        _compactSwitch(
          label: 'Panjara (Railing)',
          value: _railingEnabled,
          onChanged: _busy
              ? null
              : (value) {
                  setState(() => _railingEnabled = value);
                  unawaited(_save());
                },
        ),
      ],
    );
  }
}
